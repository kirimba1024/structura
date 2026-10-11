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
    var hasUnsavedChanges: Bool {
        documents.contains { $0.editing?.hasUnsavedChanges == true || $0.players.hasUnsavedChanges }
    }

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
        session.input.lastEscape = nil
        let active = session.workshop.activeEditor ?? session
        active.editing?.updatePreviewGeometry()
        active.startLooking()
        Task { @MainActor [weak session] in
            await Task.yield()
            guard let session,!session.closing,!self.busy else { return }
            (session.workshop.activeEditor ?? session).focusScene?()
        }
    }

    func quit(save: Bool) {
        guard let session,!closed,phase != .finishing,!session.closing else { return }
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
                if phase == .saving { quit(save: false) }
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
        try requireCurrent(targets)
        for target in targets { await target.editing?.settleAcceptedChanges() }
        try requireCurrent(targets)
        for target in targets { try await target.editing?.validateUnsavedChanges() }
        for target in targets {
            try requireCurrent(targets)
            try await target.session.players.saveAll()
        }
        for target in targets {
            try requireCurrent(targets)
            try await target.editing?.saveUnsavedChanges(refreshView: false)
        }
        var unsaved = false
        for target in targets {
            let dirty = await target.editing?.needsSaving() == true
            unsaved = unsaved || dirty
        }
        try requireCurrent(targets)
        guard !unsaved,!hasUnsavedChanges else { throw WorldError.invalid("New changes appeared while saving. Review them before quitting.") }
    }
}
