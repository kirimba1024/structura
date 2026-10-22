import Voxel
import WorldModel
import Foundation

package struct HistoryEntry: Identifiable, Equatable, Sendable {
    package let index: Int
    package let label: String
    package let changedBlocks: Int
    package let countsBlocks: Bool
    package let commandID: UUID?
    package var id: Int { index }
    package init(index: Int, label: String, changedBlocks: Int, commandID: UUID? = nil, countsBlocks: Bool = true) {
        self.index = index
        self.label = label
        self.changedBlocks = changedBlocks
        self.countsBlocks = countsBlocks
        self.commandID = commandID
    }
    package static func countDescription(_ entries: [Self]) -> String? {
        guard !entries.isEmpty,entries.allSatisfy(\.countsBlocks) else { return nil }
        let count = entries.reduce(0) { $0+$1.changedBlocks }
        guard count > 0 else { return nil }
        return "\(count.formatted()) block\(count == 1 ? "" : "s")"
    }
    package var summary: String { Self.countDescription([self]).map { label+" · "+$0 } ?? label }
}

package struct DocumentHistory: Equatable, Sendable {
    package static let maximumWorldActions = 4096
    package var entries: [HistoryEntry] = []
    package var cursor = 0
    package var savedCursor: Int?
    package var worldActions: Int
    package var capacityWarning: String? {
        guard worldActions >= (Self.maximumWorldActions*9+9)/10 else { return nil }
        return "Undo history · \(worldActions.formatted())/\(Self.maximumWorldActions.formatted()) world actions. Clear history to make room for more edits; current changes will stay."
    }
    package init(entries: [HistoryEntry] = [], cursor: Int = 0, savedCursor: Int? = nil, worldActions: Int? = nil) {
        self.entries = entries
        self.cursor = cursor
        self.savedCursor = savedCursor
        self.worldActions = worldActions ?? entries.count
    }
}

extension WorldDocument {
    package func clearHistory(revision: UInt64,id: UUID) throws -> DocumentHistory {
        try Task.checkCancellation()
        guard !saving else { throw WorldError.invalid("Wait for the current save before clearing history") }
        guard view.revision == revision else { throw WorldError.invalid("History changed; review it before clearing") }
        try begin(id)
        defer { finishOperation(id) }
        let dirty = status().isDirty
        archive.commands = []; archive.cursor = 0
        if archive.savedDigest == nil { archive.savedDigest = DocumentView().stateDigest }
        archive.savedCursor = dirty ? nil : 0
        return history()
    }

    package func history() -> DocumentHistory {
        if let cachedHistory { return cachedHistory }
        let entries = archive.commands.enumerated().map { offset,command in
            command.historyEntry(index: offset+1)
        }
        let savedCursor = archive.savedCursor ?? (archive.savedDigest == nil ? 0 : nil)
        let value = DocumentHistory(entries: entries,cursor: archive.cursor,savedCursor: savedCursor)
        cachedHistory = value
        return value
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

extension DocumentCommand {
    func historyEntry(index: Int) -> HistoryEntry {
        HistoryEntry(index: index,label: label,changedBlocks: changedBlocks,commandID: identifier,
            countsBlocks: entities == nil && !pages.isEmpty && pages.allSatisfy { change in
                if let before = change.before { return change.after.page != before.page && change.after.page.differences(from: before.page) != nil }
                return change.after.changedCells != nil
            })
    }
}
