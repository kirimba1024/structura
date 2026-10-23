import Editing
import Voxel
import Meshing
import WorldModel
import Foundation
import Observation
import Darwin

@Observable @MainActor final class ApplicationExit {
    private enum Phase { case editing,saving,finishing,closed }
    private struct SaveTarget {
        let session: DocumentSession
        let editing: EditingSession?
    }

    private var phase = Phase.editing
    private(set) var error = ""
    @ObservationIgnored var terminate: () -> Void = { Darwin._exit(0) }
    @ObservationIgnored private weak var application: AppSession?
    private var session: DocumentSession? { application?.document ?? application?.workshop.editor }
    @ObservationIgnored private var saving: Task<Void,Never>?
    @ObservationIgnored private var finishing: Task<Void,Never>?

    init(application: AppSession) { self.application = application }

    var busy: Bool { phase == .saving || phase == .finishing }
    var progress: String { phase == .finishing ? "Finishing save…" : "Saving changes…" }
    var closed: Bool { phase == .closed }
    var hasUnsavedDocumentChanges: Bool {
        application?.pendingChanges.contains { if case .template = $0 { false } else { true } } == true
    }
    var modifiedTemplates: [IndividualDraft] { application?.individual.modifiedDrafts ?? [] }
    var hasUnsavedChanges: Bool { application?.pendingChanges.isEmpty == false }

    private var documents: [DocumentSession] {
        guard let application else { return [] }
        return [application.document,application.workshop.editor].compactMap { $0 }
    }

    func request() {
        guard let session,!busy,!session.closing else { return }
        session.individual.cancel()
        for document in documents {
            document.releaseInput()
            document.editing?.pauseBackgroundWork()
        }
        (session.workshop.activeEditor ?? session).sheet = .exit
        error = ""
    }

    func continueEditing() {
        guard let session,!busy,!session.closing else { return }
        for document in documents { document.sheet = nil }
        error = ""
        let active = session.workshop.activeEditor ?? session
        active.editing?.updatePreviewGeometry()
        let navigation = active.workspaceRevision
        Task { @MainActor [weak session,weak active] in
            await Task.yield()
            guard let session,let active,!session.closing,!self.busy,
                  (session.workshop.activeEditor ?? session) === active,active.workspaceRevision == navigation,
                  active.sheet == nil,active.showsScene else { return }
            active.focusScene?()
        }
    }

    func quit(save: Bool,discardTemplates: Bool = false) {
        guard let session,!closed,phase != .finishing,!session.closing else { return }
        guard modifiedTemplates.isEmpty || discardTemplates else {
            error = "Modified templates have no saved file. Choose an explicit discard action to quit."
            (session.workshop.activeEditor ?? session).sheet = .exit
            return
        }
        if !save {
            let targets = documents.map { SaveTarget(session: $0,editing: $0.editing) }
            let journal = application?.issues.journal
            guard targets.contains(where: { $0.editing?.hasAcceptedWrites == true || $0.session.players.isSaving }) || journal?.hasPendingRecords == true else {
                complete()
                return
            }
            phase = .finishing
            for target in targets {
                target.session.cancelOpening()
                target.session.releaseInput()
                target.session.dialogs.cancel()
                target.session.players.stopAcceptingSaves()
                target.editing?.pauseBackgroundWork()
            }
            (session.workshop.activeEditor ?? session).sheet = .exit
            let accepted = saving
            finishing = Task {
                defer { finishing = nil }
                await accepted?.value
                for target in targets {
                    await target.editing?.waitForAcceptedWrites()
                    await target.session.players.waitForSaving()
                }
                await journal?.waitUntilIdle()
                complete()
            }
            return
        }
        guard !busy else { return }
        guard !session.workshop.busy else {
            error = "Wait for the structure workspace to finish before saving and quitting."
            return
        }
        let targets = documents.map { SaveTarget(session: $0,editing: $0.editing) }
        for target in targets {
            target.session.cancelOpening()
            target.session.releaseInput()
            target.editing?.pauseBackgroundWork()
        }
        phase = .saving
        error = ""
        saving = Task {
            defer { saving = nil }
            do {
                try await self.save(targets)
                if phase == .saving { quit(save: false,discardTemplates: discardTemplates) }
            } catch {
                guard phase == .saving else { return }
                phase = .editing
                if !session.closing { self.error = error.localizedDescription }
            }
        }
    }

    func waitForSaving() async { await saving?.value; await finishing?.value }

    private func complete() {
        guard !closed else { return }
        phase = .closed
        for document in documents { document.stop() }
        terminate()
    }

    private func requireCurrent(_ targets: [SaveTarget]) throws {
        let current = documents
        guard phase == .saving,current.count == targets.count,
              zip(current,targets).allSatisfy({ pair in
                  pair.0 === pair.1.session && !pair.0.closing && pair.0.editing === pair.1.editing
              }) else { throw CancellationError() }
    }

    private func save(_ targets: [SaveTarget]) async throws {
        let saving = targets.map { WorkspaceSave.Target(editing: $0.editing,players: $0.session.players) }
        try await WorkspaceSave.run(saving) { try requireCurrent(targets) }
        try requireCurrent(targets)
        guard !hasUnsavedDocumentChanges else { throw WorldError.invalid("New changes appeared while saving. Review them before quitting.") }
    }
}
