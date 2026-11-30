import Darwin
import Editing
import Foundation
import Meshing
import Observation
import Voxel
import WorldModel

@Observable @MainActor final class ApplicationExit {
    private enum Phase { case editing, saving, finishing, closed }
    @MainActor private struct SaveTarget {
        let session: DocumentSession
        let files: WorkspaceSave.Target
        var editing: EditingSession? { files.editing }

        init(_ session: DocumentSession) {
            self.session = session
            files = WorkspaceSave.Target(editing: session.editing, players: session.players)
        }
    }

    private var phase = Phase.editing
    private(set) var confirmationShown = false
    private(set) var error = ""
    @ObservationIgnored var terminate: () -> Void = { Darwin._exit(0) }
    @ObservationIgnored private weak var application: AppSession?
    private var session: DocumentSession? { application?.document ?? application?.workshop.editor }
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var finishing: Task<Void, Never>?

    init(application: AppSession) { self.application = application }

    var busy: Bool { phase == .saving || phase == .finishing }
    var progress: String {
        if phase == .finishing { return "Finishing operations…" }
        if documents.contains(where: { $0.editing?.currentChange?.isApplying == true }) {
            return "Waiting for the current edit…"
        }
        return "Saving changes…"
    }
    var closed: Bool { phase == .closed }
    var hasUnsavedDocumentChanges: Bool {
        hasUnsavedChanges
    }
    var hasUnsavedChanges: Bool { application?.pendingChanges.isEmpty == false }

    private var documents: [DocumentSession] {
        guard let application else { return [] }
        return application.documentSessions
    }

    func request() {
        guard let session, !busy, !session.closing, !confirmationShown else { return }
        session.individual.cancel()
        for document in documents {
            document.sheet = nil
            document.releaseInput(preservingPreview: true)
            document.editing?.pauseBackgroundWork()
        }
        confirmationShown = true
        error = ""
    }

    func continueEditing() {
        guard let session, !busy, !session.closing else { return }
        confirmationShown = false
        error = ""
        let active = session.workshop.activeEditor ?? session
        active.editing?.resumePreviewPreparation()
        let navigation = active.workspaceRevision
        Task { @MainActor [weak session, weak active] in
            await Task.yield()
            guard let session, let active, !session.closing, !self.busy,
                (session.workshop.activeEditor ?? session) === active, active.workspaceRevision == navigation,
                active.sheet == nil, active.showsScene
            else { return }
            active.focusScene?()
        }
    }

    func saveFiles() {
        guard let session, !busy, !session.closing else { return }
        guard !session.workshop.busy else {
            error = "Wait for the structure workspace to finish before saving."
            return
        }
        let targets = documents.map { SaveTarget($0) }
        for target in targets {
            target.session.cancelOpening()
            target.session.releaseInput(preservingPreview: true)
            target.editing?.pauseBackgroundWork()
        }
        phase = .saving
        error = ""
        confirmationShown = true
        saving = Task {
            defer { saving = nil }
            do {
                try await self.save(targets)
                if phase == .saving { phase = .editing }
            } catch {
                guard phase == .saving else { return }
                phase = .editing
                if !session.closing {
                    self.error = error is CancellationError ? "" : error.localizedDescription
                }
            }
        }
    }

    func quit() {
        guard let session, phase != .finishing, !session.closing else { return }
        application?.jigsaw.cancel()
        let targets = documents.map { SaveTarget($0) }
        let journal = application?.issues.journal
        let workshop = application?.workshop
        guard
            targets.contains(where: { $0.editing?.hasAcceptedWrites == true || $0.session.players.isSaving })
                || workshop?.hasAcceptedWrites == true || journal?.hasPendingRecords == true || application?.jigsaw.busy == true
                || application?.jigsawCommandBusy == true || saving != nil
        else {
            completeQuit()
            return
        }
        phase = .finishing
        for target in targets {
            target.session.cancelOpening()
            target.session.releaseInput(preservingPreview: true)
            target.session.dialogs.cancel()
            target.session.players.stopAcceptingSaves()
            target.editing?.pauseBackgroundWork()
        }
        confirmationShown = true
        let accepted = saving
        finishing = Task {
            defer { finishing = nil }
            await accepted?.value
            for target in targets {
                await target.editing?.waitForAcceptedWrites()
                await target.session.players.waitForSaving()
            }
            await workshop?.waitForAcceptedWrites()
            await journal?.waitUntilIdle()
            await application?.jigsawCommandTask?.value
            await application?.jigsaw.waitUntilIdle()
            completeQuit()
        }
    }

    func waitForSaving() async {
        await saving?.value
        await finishing?.value
    }

    private func completeQuit() {
        guard !closed else { return }
        confirmationShown = false
        application?.jigsaw.cancel()
        for document in documents {
            document.sheet = nil
            document.stop()
        }
        phase = .closed
        terminate()
    }

    private func requireCurrent(_ targets: [SaveTarget]) throws {
        let current = documents
        guard phase == .saving, current.count == targets.count,
            zip(current, targets).allSatisfy({ pair in
                pair.0 === pair.1.session && !pair.0.closing && pair.0.editing === pair.1.editing
            })
        else { throw CancellationError() }
    }

    private func save(_ targets: [SaveTarget]) async throws {
        application?.jigsaw.cancel()
        await application?.jigsaw.waitUntilIdle()
        try await WorkspaceSave.run(
            targets.map(\.files),
            chooseFirstSaveFile: { editing in
                try await self.chooseFirstSaveFile(for: editing, targets: targets)
            }
        ) { try requireCurrent(targets) }
        try requireCurrent(targets)
        await application?.jigsawCommandTask?.value
        guard !hasUnsavedDocumentChanges else { throw WorldError.invalid("New changes appeared while saving. Review them before leaving.") }
    }

    private func chooseFirstSaveFile(for editing: EditingSession, targets: [SaveTarget]) async throws -> URL {
        confirmationShown = false
        defer {
            if phase == .saving, session?.closing == false { confirmationShown = true }
        }
        guard try await WindowDialogs.waitForDismissedSheets(in: targets.compactMap { $0.session.dialogs.window }) else {
            throw WorldError.invalid("Close the current dialog before saving. Your changes are kept.")
        }
        try requireCurrent(targets)
        guard let destination = await editing.chooseFirstSaveFile() else { throw CancellationError() }
        return destination
    }
}
