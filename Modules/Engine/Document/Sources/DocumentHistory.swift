import Foundation
import Voxel
import WorldModel

package struct HistoryCompensation: Codable, Equatable, Sendable {
    package enum Direction: String, Codable, Sendable {
        case undo = "Undo"
        case redo = "Redo"

        package var title: String { "\(rawValue) this action only" }
        package var opposite: Self { self == .undo ? .redo : .undo }
        package func label(for action: String) -> String { "\(rawValue) \(action) only" }
    }

    package let actionID: UUID
    package let direction: Direction

    package init(actionID: UUID, direction: Direction) {
        self.actionID = actionID
        self.direction = direction
    }
}

package enum HistorySelectiveRestriction: Equatable, Sendable {
    case changeLimit, chunkCreation, structureBounds, quarantine

    package func message(for direction: HistoryCompensation.Direction) -> String {
        let reason: String
        switch self {
        case .changeLimit: reason = "\(direction.title) supports 131,072 changes in 64 chunks"
        case .chunkCreation: reason = "This action creates chunks"
        case .structureBounds: reason = "This action changes structure bounds"
        case .quarantine: reason = "This action edits quarantined records"
        }
        return reason + ". Use ordinary Undo or choose a history state to restore."
    }
}

package struct HistoryEntry: Identifiable, Equatable, Sendable {
    package let index: Int
    package let label: String
    package let changedBlocks: Int
    package let countsBlocks: Bool
    package let commandID: UUID?
    package let canInspect: Bool
    package let compensation: HistoryCompensation?
    package let selectiveRestriction: HistorySelectiveRestriction?
    package var id: Int { index }
    package init(
        index: Int, label: String, changedBlocks: Int, commandID: UUID? = nil, countsBlocks: Bool = true, canInspect: Bool? = nil,
        compensation: HistoryCompensation? = nil, selectiveRestriction: HistorySelectiveRestriction? = nil
    ) {
        self.index = index
        self.label = label
        self.changedBlocks = changedBlocks
        self.countsBlocks = countsBlocks
        self.commandID = commandID
        self.canInspect = canInspect ?? (commandID != nil)
        self.compensation = compensation
        self.selectiveRestriction = selectiveRestriction
    }
    package static func countDescription(_ entries: [Self]) -> String? {
        guard !entries.isEmpty, entries.allSatisfy(\.countsBlocks) else { return nil }
        let count = entries.reduce(0) { $0 + $1.changedBlocks }
        guard count > 0 else { return nil }
        return "\(count.formatted()) block\(count == 1 ? "" : "s")"
    }
    package var summary: String { Self.countDescription([self]).map { label + " · " + $0 } ?? label }
}

package struct DocumentHistory: Equatable, Sendable {
    package static let maximumWorldActions = 4096
    package var entries: [HistoryEntry] = []
    package var cursor = 0
    package var savedCursor: Int?
    package var worldActions: Int
    package var recordedActions: [HistoryEntry] { entries.filter { $0.compensation == nil } }
    package var activeCompensations: [UUID: HistoryEntry] {
        var result: [UUID: HistoryEntry] = [:]
        for entry in entries.prefix(cursor) {
            if let compensation = entry.compensation { result[compensation.actionID] = entry }
        }
        return result
    }
    package var selectivelyUndoneActionIDs: Set<UUID> {
        let compensations = activeCompensations
        guard !compensations.isEmpty else { return [] }
        return Set(entries.prefix(cursor).compactMap(\.commandID).filter { compensations[$0]?.compensation?.direction == .undo })
    }
    package var capacityWarning: String? {
        guard worldActions >= (Self.maximumWorldActions * 9 + 9) / 10 else { return nil }
        return
            "Undo history · \(worldActions.formatted())/\(Self.maximumWorldActions.formatted()) world actions. Clear history to make room for more edits; current changes will stay."
    }
    package init(entries: [HistoryEntry] = [], cursor: Int = 0, savedCursor: Int? = nil, worldActions: Int? = nil) {
        self.entries = entries
        self.cursor = cursor
        self.savedCursor = savedCursor
        self.worldActions = worldActions ?? entries.count
    }
}

extension WorldDocument {
    package func clearHistory(revision: UInt64, id: UUID) throws -> DocumentHistory {
        try Task.checkCancellation()
        guard !saving else { throw WorldError.invalid("Wait for the current save before clearing history") }
        guard view.revision == revision else { throw WorldError.invalid("History changed; review it before clearing") }
        try begin(id)
        defer { finishOperation(id) }
        let dirty = status().isDirty
        archive.commands = []
        archive.cursor = 0
        if archive.savedDigest == nil { archive.savedDigest = DocumentView().stateDigest }
        archive.savedCursor = dirty ? nil : 0
        return history()
    }

    package func discardRedo() async -> DocumentHistory {
        while operation != nil || saveBarrier {
            if operation != nil {
                await waitForOperation()
            } else {
                await withCheckedContinuation { saveBarrierWaiters.append($0) }
            }
        }
        guard archive.cursor < archive.commands.count else { return history() }
        if let savingCursor, savingCursor > archive.cursor { self.savingCursor = nil }
        archive.discardRedo()
        return history()
    }

    package func history() -> DocumentHistory {
        if let cachedHistory { return cachedHistory }
        let entries = archive.commands.enumerated().map { offset, command in
            command.historyEntry(index: offset + 1)
        }
        let savedCursor = archive.savedCursor ?? (archive.savedDigest == nil ? 0 : nil)
        let value = DocumentHistory(entries: entries, cursor: archive.cursor, savedCursor: savedCursor)
        cachedHistory = value
        return value
    }

    package func travel(to target: Int, id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer {
            finishOperation(id)
            committing = false
        }
        let cursor = archive.cursor
        guard (0...archive.commands.count).contains(target) else { throw WorldError.invalid("This history state no longer exists") }
        guard target != cursor else { return DocumentChange(view: view, affected: [], changedBlocks: 0, label: "No change") }
        let forward = target > cursor
        let steps = forward ? Array(archive.commands[cursor..<target]) : Array(archive.commands[target..<cursor].reversed())
        let action = forward ? "Redo" : "Undo"
        let label = steps.count == 1 ? "\(action) \(steps[0].label)" : "\(action) \(steps.count) actions"
        var next = archive
        next.cursor = target
        return try await commit(next, commands: steps, forward: forward, label: label, id: id)
    }
}

extension DocumentCommand {
    var selectiveRestriction: HistorySelectiveRestriction? {
        let columnUpperBound = pages.count + (entities?.count ?? 0) + (created?.count ?? 0) + (quarantine == nil ? 0 : 1)
        if changedBlocks > 131_072 || columnUpperBound > 64 && columns.count > 64 { return .changeLimit }
        if created?.isEmpty == false { return .chunkCreation }
        if extent != nil { return .structureBounds }
        if quarantine != nil { return .quarantine }
        return nil
    }

    func historyEntry(index: Int) -> HistoryEntry {
        HistoryEntry(
            index: index, label: label, changedBlocks: changedBlocks, commandID: identifier,
            countsBlocks: countsBlocks, compensation: compensation, selectiveRestriction: selectiveRestriction)
    }
}
