import Editing
import Voxel
import Meshing
import WorldModel
import Foundation
import Observation
import Darwin

@Observable @MainActor final class ApplicationExit {
    private enum Phase { case editing,saving,finishing,closed }
    private enum Destination { case application,mainMenu }
    private struct SaveTarget {
        let session: DocumentSession
        let editing: EditingSession?
    }

    private var phase = Phase.editing
    private(set) var error = ""
    @ObservationIgnored var terminate: () -> Void = { Darwin._exit(0) }
    @ObservationIgnored var returnToMainMenu: @MainActor () async -> Void = {}
    @ObservationIgnored private weak var application: AppSession?
    private var session: DocumentSession? { application?.document ?? application?.workshop.editor }
    @ObservationIgnored private var saving: Task<Void,Never>?
    @ObservationIgnored private var finishing: Task<Void,Never>?
    @ObservationIgnored private var returning: Task<Void,Never>?

    init(application: AppSession) { self.application = application }

    var busy: Bool { phase == .saving || phase == .finishing }
    var progress: String { phase == .finishing ? "Finishing operations…" : "Saving changes…" }
    var closed: Bool { phase == .closed }
    var hasUnsavedDocumentChanges: Bool {
        application?.pendingChanges.contains { if case .template = $0 { false } else { true } } == true
    }
    var modifiedTemplates: [IndividualDraft] { application?.individual.modifiedDrafts ?? [] }
    var hasUnsavedChanges: Bool { application?.pendingChanges.isEmpty == false }
    var canReturnToMainMenu: Bool {
        documents.contains { $0.editing != nil || $0.openingStage != nil } || application?.workshop.active == true || application?.workshop.collectionShown == true || application?.jigsaw.project != nil || application?.individual.hasContent == true
    }

    private var documents: [DocumentSession] {
        guard let application else { return [] }
        return application.documentSessions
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

    func saveFiles() { quit(save: true,closeAfterSaving: false) }

    func quit(save: Bool,discardTemplates: Bool = false,closeAfterSaving: Bool = true) {
        leave(save: save,discardTemplates: discardTemplates,closeAfterSaving: closeAfterSaving,to: .application)
    }

    func mainMenu(save: Bool = false,discardTemplates: Bool = false) {
        guard canReturnToMainMenu else { return }
        leave(save: save,discardTemplates: discardTemplates,closeAfterSaving: true,to: .mainMenu)
    }

    private func leave(save: Bool,discardTemplates: Bool,closeAfterSaving: Bool,to destination: Destination) {
        guard let session,!closed,phase != .finishing,!session.closing else { return }
        guard modifiedTemplates.isEmpty || discardTemplates || !closeAfterSaving else {
            error = "Modified templates have no saved file. Choose an explicit discard action to leave."
            (session.workshop.activeEditor ?? session).sheet = .exit
            return
        }
        if !save {
            application?.jigsaw.cancel()
            let targets = documents.map { SaveTarget(session: $0,editing: $0.editing) }
            let journal = application?.issues.journal
            guard targets.contains(where: { $0.editing?.hasAcceptedWrites == true || $0.session.players.isSaving || $0.session.jigsawPartID != nil }) || journal?.hasPendingRecords == true || application?.jigsaw.busy == true || application?.jigsawCommandBusy == true else {
                complete(destination)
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
                await application?.jigsawCommandTask?.value
                await application?.jigsaw.waitUntilIdle()
                for target in targets { await target.session.releaseJigsawFile() }
                complete(destination)
            }
            return
        }
        guard !busy else { return }
        guard !session.workshop.busy else {
            error = "Wait for the structure workspace to finish before saving and leaving."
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
        for document in documents { document.sheet = nil }
        saving = Task {
            defer { saving = nil }
            do {
                let deadline = Date(timeIntervalSinceNow: 3)
                while targets.contains(where: { $0.session.dialogs.window?.attachedSheet != nil }),Date() < deadline {
                    try await Task.sleep(for: .milliseconds(20))
                }
                guard !targets.contains(where: { $0.session.dialogs.window?.attachedSheet != nil }) else {
                    throw WorldError.invalid("Close the current dialog before saving. Your changes are kept.")
                }
                try await self.save(targets)
                if phase == .saving {
                    if closeAfterSaving { leave(save: false,discardTemplates: discardTemplates,closeAfterSaving: true,to: destination) }
                    else { phase = .editing; (session.workshop.activeEditor ?? session).sheet = .exit }
                }
            } catch {
                guard phase == .saving else { return }
                phase = .editing
                if !session.closing {
                    self.error = error is CancellationError ? "" : error.localizedDescription
                    (session.workshop.activeEditor ?? session).sheet = .exit
                }
            }
        }
    }

    func waitForSaving() async { await saving?.value; await finishing?.value; await returning?.value }

    private func complete(_ destination: Destination) {
        guard !closed else { return }
        application?.jigsaw.cancel()
        for document in documents { document.sheet = nil; document.stop() }
        if destination == .application { phase = .closed; terminate() }
        else {
            phase = .finishing
            returning = Task {
                await returnToMainMenu()
                phase = .closed
                returning = nil
            }
        }
    }

    private func requireCurrent(_ targets: [SaveTarget]) throws {
        let current = documents
        guard phase == .saving,current.count == targets.count,
              zip(current,targets).allSatisfy({ pair in
                  pair.0 === pair.1.session && !pair.0.closing && pair.0.editing === pair.1.editing
              }) else { throw CancellationError() }
    }

    private func save(_ targets: [SaveTarget]) async throws {
        application?.jigsaw.cancel()
        await application?.jigsaw.waitUntilIdle()
        let saving = targets.map { WorkspaceSave.Target(editing: $0.editing,players: $0.session.players) }
        try await WorkspaceSave.run(saving) { try requireCurrent(targets) }
        try requireCurrent(targets)
        await application?.jigsawCommandTask?.value
        if application?.jigsaw.project != nil, let session {
            try await session.saveJigsawProjectNow()
        }
        guard !hasUnsavedDocumentChanges else { throw WorldError.invalid("New changes appeared while saving. Review them before leaving.") }
    }
}
