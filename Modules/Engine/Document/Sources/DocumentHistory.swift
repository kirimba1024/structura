import Voxel
import Meshing
import WorldModel
import Foundation

package struct HistoryEntry: Identifiable, Sendable {
    package let index: Int
    package let label: String
    package let changedBlocks: Int
    package let commandID: UUID?
    package var id: Int { index }
    package init(index: Int, label: String, changedBlocks: Int, commandID: UUID? = nil) {
        self.index = index
        self.label = label
        self.changedBlocks = changedBlocks
        self.commandID = commandID
    }
}

package struct DocumentHistory: Sendable {
    package var entries: [HistoryEntry] = []
    package var cursor = 0
    package var savedCursor: Int?
    package init(entries: [HistoryEntry] = [], cursor: Int = 0, savedCursor: Int? = nil) {
        self.entries = entries
        self.cursor = cursor
        self.savedCursor = savedCursor
    }
}

extension WorldDocument {
    package func history() -> DocumentHistory {
        let entries = archive.commands.enumerated().map { offset,command in
            HistoryEntry(index: offset+1,label: command.label,changedBlocks: command.changedBlocks,commandID: command.identifier)
        }
        let savedCursor = archive.savedCursor ?? (archive.savedDigest == nil ? 0 : nil)
        return DocumentHistory(entries: entries,cursor: archive.cursor,savedCursor: savedCursor)
    }

    package func travel(to target: Int,id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer { finishOperation(id); committing = false }
        let cursor = archive.cursor
        guard (0...archive.commands.count).contains(target) else { throw WorldError.invalid("This history state no longer exists") }
        guard target != cursor else { return DocumentChange(view: view,affected: [],changedBlocks: 0,label: "No change") }
        let forward = target > cursor
        let steps = forward ? Array(archive.commands[cursor..<target]) : Array(archive.commands[target..<cursor].reversed())
        let action = forward ? "Redo" : "Undo"
        let label = steps.count == 1 ? "\(action) \(steps[0].label)" : "\(action) \(steps.count) actions"
        var next = archive
        next.cursor = target
        return try await commit(next,commands: steps,forward: forward,label: label,id: id)
    }
}
