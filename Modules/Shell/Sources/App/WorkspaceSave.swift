import AppKit
import DataEditing
import Editing
import Foundation
import UniformTypeIdentifiers
import WorldModel

@MainActor enum WorkspaceSave {
    @MainActor struct Target {
        let editing: EditingSession?
        let players: PlayerSession
        let change: EditingOperations.ChangeResult?
        let confirmedRevision: UInt64?

        init(editing: EditingSession?, players: PlayerSession, confirmedRevision: UInt64? = nil) {
            self.editing = editing
            self.players = players
            self.confirmedRevision = confirmedRevision
            change = editing?.currentChange
        }

        func waitForEdits() async throws {
            try await change?.waitForSave()
            await editing?.settleAcceptedChanges(preservingChange: true)
        }
    }

    static func firstStructureFile(using dialogs: WindowDialogs) async -> URL? {
        let panel = NSSavePanel()
        panel.title = "Save new structure"
        panel.allowedContentTypes = [UTType(filenameExtension: "nbt") ?? .data]
        panel.nameFieldStringValue = "Untitled structure.nbt"
        panel.message = "Choose the file for this structure. Future Save actions will update it. Undo history stays in this session."
        guard await dialogs.response(to: panel) == .OK else { return nil }
        return dialogs.selectedFile(in: panel)
    }

    static func run(
        _ targets: [Target], chooseFirstSaveFile: (@MainActor (EditingSession) async throws -> URL)? = nil, refreshView: Bool = false,
        beforeWriting: () async throws -> Void = {}, checkCurrent: () throws -> Void
    ) async throws {
        try checkCurrent()
        for target in targets {
            try await target.waitForEdits()
            try checkCurrent()
        }
        for target in targets { try await target.editing?.validateUnsavedChanges() }
        var documents: [(editing: EditingSession, destination: URL?, revision: UInt64?)] = []
        for target in targets {
            guard let editing = target.editing, await editing.needsSaving() else { continue }
            try checkCurrent()
            let destination: URL?
            if editing.isNewStructure {
                try editing.validateSave()
                if let chooseFirstSaveFile {
                    destination = try await chooseFirstSaveFile(editing)
                } else {
                    guard let file = await editing.chooseFirstSaveFile() else { throw CancellationError() }
                    destination = file
                }
            } else {
                destination = nil
            }
            documents.append((editing, destination, target.confirmedRevision))
        }
        try await beforeWriting()
        for target in targets {
            try checkCurrent()
            try await target.players.saveAll()
        }
        for (editing, destination, revision) in documents {
            try checkCurrent()
            try await editing.saveAccepted(refreshView: refreshView, destination: destination, expectedRevision: revision)
        }
        var unsaved = false
        for target in targets {
            let dirty = await target.editing?.needsSaving() == true
            unsaved =
                unsaved || dirty || target.players.hasUnsavedChanges || target.players.hasUnacceptedInput
                || target.editing?.objectModel.dataInput.isDirty == true
        }
        try checkCurrent()
        guard !unsaved else { throw WorldError.invalid("New changes appeared while saving. Review them before leaving.") }
    }
}
