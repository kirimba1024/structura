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

        init(editing: EditingSession?, players: PlayerSession) {
            self.editing = editing
            self.players = players
            change = editing?.currentChange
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
        _ targets: [Target], chooseFirstSaveFile: (@MainActor (EditingSession) async throws -> URL)? = nil, checkCurrent: () throws -> Void
    ) async throws {
        try checkCurrent()
        for target in targets {
            try await target.change?.waitForSave()
            await target.editing?.settleAcceptedChanges(preservingChange: true)
            try checkCurrent()
        }
        for target in targets { try await target.editing?.validateUnsavedChanges() }
        for target in targets {
            try checkCurrent()
            try await target.players.saveAll()
        }
        for target in targets {
            try checkCurrent()
            guard let editing = target.editing, await editing.needsSaving() else { continue }
            let destination: URL?
            if editing.isNewStructure, let chooseFirstSaveFile {
                try editing.validateSave()
                destination = try await chooseFirstSaveFile(editing)
            } else {
                destination = nil
            }
            try checkCurrent()
            try await editing.saveAccepted(refreshView: false, destination: destination)
        }
        var unsaved = false
        for target in targets {
            let dirty = await target.editing?.needsSaving() == true
            unsaved =
                unsaved || dirty || target.players.hasUnsavedChanges || target.players.hasUnacceptedInput
                || target.editing?.objectModel.dataInput.isDirty == true
        }
        try checkCurrent()
        guard !unsaved else { throw WorldError.invalid("New changes appeared while saving. Review them before quitting.") }
    }
}
