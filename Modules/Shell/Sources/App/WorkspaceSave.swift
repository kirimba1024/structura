import AppKit
import DataEditing
import Editing
import Foundation
import UniformTypeIdentifiers
import WorldModel

@MainActor enum WorkspaceSave {
    struct Target {
        let editing: EditingSession?
        let players: PlayerSession
    }

    static func firstStructureFile(using dialogs: WindowDialogs) async -> URL? {
        let panel = NSSavePanel()
        panel.title = "Save new structure"
        panel.allowedContentTypes = [UTType(filenameExtension: "nbt") ?? .data]
        panel.nameFieldStringValue = "Untitled structure.nbt"
        panel.message = "Choose the file for this structure. Future Save actions will update it. Undo history stays in this session."
        guard await dialogs.response(to: panel) == .OK else { return nil }
        return panel.url
    }

    static func run(_ targets: [Target], checkCurrent: () throws -> Void) async throws {
        try checkCurrent()
        for target in targets { await target.editing?.settleAcceptedChanges() }
        try checkCurrent()
        for target in targets { try await target.editing?.validateUnsavedChanges() }
        for target in targets {
            try checkCurrent()
            try await target.players.saveAll()
        }
        for target in targets {
            try checkCurrent()
            try await target.editing?.saveUnsavedChanges(refreshView: false)
        }
        var unsaved = false
        for target in targets {
            let dirty = await target.editing?.needsSaving() == true
            unsaved = unsaved || dirty || target.players.hasUnsavedChanges || target.players.hasUnacceptedInput
        }
        try checkCurrent()
        guard !unsaved else { throw WorldError.invalid("New changes appeared while saving. Review them before quitting.") }
    }
}
