import Voxel
import Meshing
import Document
import WorldModel
import Foundation
import Observation

@Observable @MainActor  package final class EditingHistory {
    package init() {}

    private struct PlayerAction {
        let identifier = UUID()
        let label: String
        let identity: String
        let before: String
        let after: String
        let snapshot: @MainActor () -> String?
        let inspection: (@MainActor (String) async throws -> WorldEntity)?
        let selectiveChange: (@MainActor (Bool) async throws -> Void)?
        let change: @MainActor (Bool) async throws -> Void
    }

    private enum Action {
        case world(HistoryEntry)
        case player(PlayerAction)

        var label: String {
            switch self {
            case .world(let entry): entry.label
            case .player(let action): action.label
            }
        }
        var worldIndex: Int? {
            if case .world(let entry) = self { return entry.index }
            return nil
        }
    }

    private var actions: [Action] = []
    private struct WorldSelection {
        let before: EditingSelectionModel.Snapshot
        let after: EditingSelectionModel.Snapshot
        let restore: @MainActor (EditingSelectionModel.Snapshot) -> Void
    }
    private var selections: [UUID: WorldSelection] = [:]
    package private(set) var cursor = 0
    package private(set) var running = false
    private var world = DocumentHistory()
    package var canUndo: Bool { cursor > 0 }
    package var canRedo: Bool { cursor < actions.count }
    package var presentation: DocumentHistory {
        let entries = actions.enumerated().map { offset,action in
            let blocks: Int
            if case .world(let entry) = action { blocks = entry.changedBlocks } else { blocks = 0 }
            let countsBlocks: Bool
            if case .world(let entry) = action { countsBlocks = entry.countsBlocks } else { countsBlocks = false }
            let commandID: UUID?
            switch action {
            case .world(let entry): commandID = entry.commandID
            case .player(let action): commandID = action.identifier
            }
            return HistoryEntry(index: offset+1,label: action.label,changedBlocks: blocks,commandID: commandID,countsBlocks: countsBlocks)
        }
        return DocumentHistory(entries: entries,cursor: cursor,savedCursor: actions.allSatisfy { $0.worldIndex != nil } ? world.savedCursor : nil,worldActions: world.worldActions)
    }

    package func reset(to history: DocumentHistory) {
        actions = history.entries.map(Action.world); cursor = history.cursor
        selections = [:]; world = history
    }

    package func reconcile(_ history: DocumentHistory) {
        defer { world = history }
        let retained = Set(history.entries.compactMap(\.commandID))
        selections = selections.filter { retained.contains($0.key) }
        guard !running else { return }
        if actions.allSatisfy({ $0.worldIndex != nil }) {
            actions = history.entries.map(Action.world); cursor = history.cursor
        } else if history.cursor > world.cursor {
            actions = Array(actions.prefix(cursor))
            actions += history.entries.filter { $0.index > world.cursor && $0.index <= history.cursor }.map(Action.world)
            cursor = actions.count
        }
    }

    package func recordSelection(before: EditingSelectionModel.Snapshot,after: EditingSelectionModel.Snapshot,
                                 restore: @escaping @MainActor (EditingSelectionModel.Snapshot) -> Void) {
        guard let command = world.entries.first(where: { $0.index == world.cursor })?.commandID else { return }
        selections[command] = WorldSelection(before: before,after: after,restore: restore)
    }

    package func recordPlayer(_ label: String,identity: String,before: String,after: String,snapshot: @escaping @MainActor () -> String?,inspection: (@MainActor (String) async throws -> WorldEntity)? = nil,selectiveChange: (@MainActor (Bool) async throws -> Void)? = nil,change: @escaping @MainActor (Bool) async throws -> Void) {
        actions = Array(actions.prefix(cursor))
        actions.append(.player(PlayerAction(label: label,identity: identity,before: before,after: after,snapshot: snapshot,inspection: inspection,selectiveChange: selectiveChange,change: change)))
        cursor = actions.count
    }

    package func discardPlayerActions() {
        let kept = actions.prefix(cursor).filter { $0.worldIndex != nil }.count
        actions.removeAll { $0.worldIndex == nil }; cursor = kept
    }

    package func worldCommand(_ entry: HistoryEntry) -> UUID? {
        guard let identifier = entry.commandID else { return nil }
        return actions.compactMap { action -> UUID? in
            if case .world(let value) = action,value.commandID == identifier { return identifier }
            return nil
        }.first
    }

    package func inspectPlayer(_ entry: HistoryEntry) async throws -> (WorldEntity,WorldEntity)? {
        guard let identifier = entry.commandID else { return nil }
        for action in actions {
            guard case .player(let value) = action,value.identifier == identifier,let inspect = value.inspection else { continue }
            return (try await inspect(value.before),try await inspect(value.after))
        }
        return nil
    }

    package func undoOnly(_ entry: HistoryEntry,document: WorldDocument,id: UUID,changed: @MainActor (DocumentChange) async -> Void) async throws {
        guard !running,let identifier = entry.commandID,let index = presentation.entries.firstIndex(where: { $0.commandID == identifier }),index < cursor else {
            throw WorldError.invalid("Choose an applied action that is still in history")
        }
        let selected = actions[index]
        if case .player(let action) = selected {
            guard action.snapshot() == action.after,!actions[(index+1)..<cursor].contains(where: {
                if case .player(let later) = $0 { return later.identity == action.identity }
                return false
            }) else { throw WorldError.invalid("Cannot undo only this action: this player has later changes or pending input. Nothing was changed") }
        }
        running = true
        defer { running = false }
        try Task.checkCancellation()
        switch selected {
        case .world:
            let revision = await document.revision
            let result = try await document.undoOnly(identifier,revision: revision,id: id)
            let next = await document.history()
            guard let added = next.entries.last else { preconditionFailure("Accepted inverse is missing from history") }
            actions = Array(actions.prefix(cursor))+[.world(added)]; cursor = actions.count; world = next
            await changed(result)
        case .player(let action):
            let reverse = action.selectiveChange ?? action.change
            try await reverse(false)
            recordPlayer("Undo \(action.label) only",identity: action.identity,before: action.after,after: action.before,snapshot: action.snapshot,inspection: action.inspection) { forward in
                try await reverse(!forward)
            }
        }
    }

    package func travel(to target: Int,document: WorldDocument,id: UUID,changed: @MainActor (DocumentChange) async -> Void) async throws {
        guard !running,(0...actions.count).contains(target) else { return }
        try validatePlayers(to: target)
        running = true
        defer { running = false }
        while cursor != target {
            try Task.checkCancellation()
            let forward = target > cursor
            let index = forward ? cursor : cursor-1
            let action = actions[index]
            switch action {
            case .player(let action):
                try await action.change(forward)
                cursor += forward ? 1 : -1
            case .world:
                var destination = forward ? cursor+1 : cursor-1
                while destination != target {
                    let next = forward ? destination : destination-1
                    guard actions[next].worldIndex != nil else { break }
                    destination += forward ? 1 : -1
                }
                let worldTarget = actions.prefix(destination).compactMap(\.worldIndex).last ?? 0
                let traversed = forward ? Array(actions[cursor..<destination]) : Array(actions[destination..<cursor].reversed())
                let selection = traversed.compactMap { action -> WorldSelection? in
                    guard case .world(let entry) = action,let id = entry.commandID else { return nil }
                    return selections[id]
                }.last
                let result = try await document.travel(to: worldTarget,id: id)
                cursor = destination
                if let selection { selection.restore(forward ? selection.after : selection.before) }
                await changed(result)
            }
        }
    }

    private func validatePlayers(to target: Int) throws {
        let forward = target > cursor
        let indices = forward ? Array(cursor..<target) : Array((target..<cursor).reversed())
        var snapshots: [String: String] = [:]
        for index in indices {
            guard case .player(let action) = actions[index] else { continue }
            let current = snapshots[action.identity] ?? action.snapshot()
            guard current == (forward ? action.before : action.after) else {
                throw WorldError.invalid("The player draft changed after this move. History was kept unchanged; finish these changes or use Discard drafts and reload.")
            }
            snapshots[action.identity] = forward ? action.after : action.before
        }
    }
}
