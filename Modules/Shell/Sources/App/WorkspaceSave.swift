import Editing
import DataEditing
import WorldModel

@MainActor enum WorkspaceSave {
    struct Target {
        let editing: EditingSession?
        let players: PlayerSession
    }

    static func run(_ targets: [Target],checkCurrent: () throws -> Void) async throws {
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
            unsaved = unsaved || dirty || target.players.hasUnsavedChanges
        }
        try checkCurrent()
        guard !unsaved else { throw WorldError.invalid("New changes appeared while saving. Review them before quitting.") }
    }
}
