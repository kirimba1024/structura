import Document
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class EditingHistory {
    package init() {}

    package struct PlayerSnapshot: Equatable {
        package let text: String
        package let value: NBT?
        package init(text: String, value: NBT? = nil) {
            self.text = text
            self.value = value
        }
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.text.utf8.elementsEqual(rhs.text.utf8) && lhs.value == rhs.value
        }
        var byteCount: Int { text.utf8.count + (value?.byteCount ?? 0) }
    }

    private struct PlayerAction {
        let identifier = UUID()
        let label: String
        let identity: String
        let before: PlayerSnapshot
        let after: PlayerSnapshot
        let snapshot: @MainActor (PlayerSnapshot) async throws -> PlayerSnapshot?
        let available: @MainActor () -> Bool
        let inspection: (@MainActor (NBT) throws -> WorldEntity)?
        let selectiveChange: (@MainActor (Bool) async throws -> Void)?
        let change: @MainActor (Bool) async throws -> Void
        let estimatedBytes: Int
        let compensation: HistoryCompensation?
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
        var contentID: UUID? {
            switch self {
            case .world(let entry): entry.commandID
            case .player(let action): action.identifier
            }
        }
        var compensation: HistoryCompensation? {
            switch self {
            case .world(let entry): entry.compensation
            case .player(let action): action.compensation
            }
        }
    }

    private static let byteLimit = 256 << 20
    private var actions: [Action] = []
    package struct ReplacementState {
        let clearInside: Bool
        let restore: @MainActor (Bool) -> Void
    }
    private struct WorldSelection {
        let before: EditingSelectionModel.Snapshot
        let after: EditingSelectionModel.Snapshot
        let restore: @MainActor (EditingSelectionModel.Snapshot) -> Void
        let replacement: ReplacementState?
        let estimatedBytes: Int
    }
    private var selections: [UUID: WorldSelection] = [:]
    package var currentWorldCursor: Int { world.cursor }
    private var baseWorldIndex = 0
    package private(set) var cursor = 0
    package private(set) var running = false
    private var world = DocumentHistory()
    package var canUndo: Bool { cursor > 0 }
    package var canRedo: Bool { cursor < actions.count }
    package var presentation: DocumentHistory {
        let entries = actions.enumerated().map { offset, action in
            let blocks: Int
            if case .world(let entry) = action { blocks = entry.changedBlocks } else { blocks = 0 }
            let countsBlocks: Bool
            if case .world(let entry) = action { countsBlocks = entry.countsBlocks } else { countsBlocks = false }
            let canInspect: Bool
            let selectiveRestriction: HistorySelectiveRestriction?
            switch action {
            case .world(let entry):
                canInspect = entry.canInspect
                selectiveRestriction = entry.selectiveRestriction
            case .player(let action):
                canInspect = action.inspection != nil
                selectiveRestriction = nil
            }
            return HistoryEntry(
                index: offset + 1, label: action.label, changedBlocks: blocks, commandID: action.contentID, countsBlocks: countsBlocks, canInspect: canInspect,
                compensation: action.compensation, selectiveRestriction: selectiveRestriction)
        }
        let saved: Int?
        if actions.contains(where: { if case .player = $0 { true } else { false } }) {
            saved = nil
        } else if world.savedCursor == baseWorldIndex {
            saved = 0
        } else {
            saved = world.savedCursor.flatMap { index in actions.firstIndex { $0.worldIndex == index }.map { $0 + 1 } }
        }
        return DocumentHistory(entries: entries, cursor: cursor, savedCursor: saved, worldActions: world.worldActions)
    }

    package func reset(to history: DocumentHistory) {
        actions = history.entries.map(Action.world)
        cursor = history.cursor
        selections = [:]
        baseWorldIndex = 0
        world = history
        trim()
    }

    package func reconcile(_ history: DocumentHistory) {
        defer { world = history }
        let retained = Set(history.entries.compactMap(\.commandID))
        selections = selections.filter { retained.contains($0.key) }
        guard !running else { return }
        if actions.allSatisfy({ $0.worldIndex != nil }) {
            actions = history.entries.filter { $0.index > baseWorldIndex }.map(Action.world)
            cursor = max(0, history.cursor - baseWorldIndex)
        } else if history.cursor > world.cursor {
            actions = Array(actions.prefix(cursor))
            let applied = actions.count
            let incoming = history.entries.filter { $0.index > world.cursor }
            actions += incoming.map(Action.world)
            cursor = applied + incoming.filter { $0.index <= history.cursor }.count
        } else if history.cursor < world.cursor {
            cursor = actions.firstIndex { ($0.worldIndex ?? 0) > history.cursor } ?? actions.count
        }
        trim()
    }

    @discardableResult package func recordSelection(
        before: EditingSelectionModel.Snapshot, after: EditingSelectionModel.Snapshot, replacement: ReplacementState? = nil,
        restore: @escaping @MainActor (EditingSelectionModel.Snapshot) -> Void
    ) -> Bool {
        guard let command = world.entries.first(where: { $0.index == world.cursor })?.commandID,
            let action = actions.prefix(cursor).first(where: { $0.contentID == command })
        else { return false }
        let bytes = editorHistorySelectionBytes(before) + editorHistorySelectionBytes(after)
        guard cost(action) - (selections[command]?.estimatedBytes ?? 0) + bytes <= Self.byteLimit else { return false }
        selections[command] = WorldSelection(before: before, after: after, restore: restore, replacement: replacement, estimatedBytes: bytes)
        trim()
        return true
    }

    package func recordPlayer(
        _ label: String, document: WorldDocument, identity: String, before: String, after: String, snapshot: @escaping @MainActor () async throws -> String?,
        available: @escaping @MainActor () -> Bool = { true },
        selectiveChange: (@MainActor (Bool) async throws -> Void)? = nil, change: @escaping @MainActor (Bool) async throws -> Void
    ) async {
        await recordPlayer(
            label, document: document, identity: identity, before: PlayerSnapshot(text: before), after: PlayerSnapshot(text: after),
            snapshot: { _ in try await snapshot().map { PlayerSnapshot(text: $0) } }, available: available, selectiveChange: selectiveChange,
            change: change)
    }

    package func recordPlayer(
        _ label: String, document: WorldDocument, identity: String, before: PlayerSnapshot, after: PlayerSnapshot,
        snapshot: @escaping @MainActor (PlayerSnapshot) async throws -> PlayerSnapshot?,
        available: @escaping @MainActor () -> Bool = { true },
        inspection: (@MainActor (NBT) throws -> WorldEntity)? = nil, selectiveChange: (@MainActor (Bool) async throws -> Void)? = nil,
        change: @escaping @MainActor (Bool) async throws -> Void
    ) async {
        guard before != after else { return }
        await appendPlayer(
            PlayerAction(
                label: label, identity: identity, before: before, after: after, snapshot: snapshot, available: available, inspection: inspection,
                selectiveChange: selectiveChange, change: change, estimatedBytes: before.byteCount + after.byteCount, compensation: nil),
            in: document)
    }

    private func appendPlayer(_ action: PlayerAction, in document: WorldDocument) async {
        actions = Array(actions.prefix(cursor)) + [.player(action)]
        cursor = actions.count
        trim()
        reconcile(await document.discardRedo())
    }

    private func cost(_ action: Action) -> Int {
        var state = 0
        if case .world(let entry) = action, let id = entry.commandID { state += selections[id]?.estimatedBytes ?? 0 }
        if case .player(let player) = action { state += player.estimatedBytes }
        return state
    }

    private func releaseUnreachableStates() {
        let retained = Set(actions.compactMap(\.contentID))
        selections = selections.filter { retained.contains($0.key) }
    }

    private func trim() {
        var bytes = actions.reduce(0) { $0 + cost($1) }
        while cursor > 1, actions.count > 8192 || bytes > Self.byteLimit {
            let first = actions.removeFirst()
            bytes -= cost(first)
            if let index = first.worldIndex { baseWorldIndex = index }
            cursor -= 1
        }
        while actions.count > cursor, actions.count > 8192 || bytes > Self.byteLimit {
            let last = actions.removeLast()
            bytes -= cost(last)
        }
        releaseUnreachableStates()
    }

    package func discardPlayerActions(for identities: Set<String>? = nil) {
        let previous = cursor
        cursor = 0
        actions = actions.enumerated().compactMap { index, action in
            if case .player(let player) = action, identities?.contains(player.identity) ?? true { return nil }
            if index < previous { cursor += 1 }
            return action
        }
        releaseUnreachableStates()
    }

    package func worldCommand(_ entry: HistoryEntry) -> UUID? {
        guard let identifier = entry.commandID else { return nil }
        return actions.compactMap { action -> UUID? in
            if case .world(let value) = action, value.commandID == identifier { return identifier }
            return nil
        }.first
    }

    package func inspectPlayer(_ entry: HistoryEntry) throws -> (WorldEntity, WorldEntity)? {
        try Task.checkCancellation()
        guard let identifier = entry.commandID else { return nil }
        for action in actions {
            guard case .player(let value) = action, value.identifier == identifier, let inspect = value.inspection,
                let before = value.before.value, let after = value.after.value
            else { continue }
            return (try inspect(before), try inspect(after))
        }
        return nil
    }

    package func undoOnly(_ entry: HistoryEntry, document: WorldDocument, id: UUID, changed: @MainActor (DocumentChange) async -> Void) async throws {
        try await changeOnly(entry, direction: .undo, document: document, id: id, changed: changed)
    }

    package func changeOnly(
        _ entry: HistoryEntry, direction: HistoryCompensation.Direction, document: WorldDocument, id: UUID,
        changed: @MainActor (DocumentChange) async -> Void
    ) async throws {
        guard !running, let identifier = entry.commandID, let index = actions.prefix(cursor).firstIndex(where: { $0.contentID == identifier })
        else {
            throw WorldError.invalid("Choose an action in the current history state")
        }
        let original = actions[index]
        guard original.compensation == nil else { throw WorldError.invalid("Choose the original action for selective Undo or Redo") }
        let effectIndex = actions[(index + 1)..<cursor].lastIndex { $0.compensation?.actionID == identifier } ?? index
        let effect = actions[effectIndex]
        guard direction == (effect.compensation?.direction.opposite ?? .undo) else {
            throw WorldError.invalid("The action’s selective state changed. Choose the action again")
        }
        running = true
        defer { running = false }
        try Task.checkCancellation()
        switch original {
        case .world:
            let revision = await document.revision
            let result = try await document.changeOnly(identifier, direction: direction, revision: revision, id: id)
            let next = await document.history()
            guard let added = next.entries.last(where: { $0.commandID == result.commandID }) else {
                preconditionFailure("Accepted compensation is missing from history")
            }
            actions = Array(actions.prefix(cursor)) + [.world(added)]
            cursor = actions.count
            world = next
            trim()
            await changed(result)
        case .player(let action):
            let forward = direction == .redo
            let expected = forward ? action.before : action.after
            let replacement = forward ? action.after : action.before
            let unavailable = "Cannot \(direction.rawValue.lowercased()) only this action. This player has later changes or pending input. Nothing was changed"
            guard action.available(), try await action.snapshot(expected) == expected, action.available() else { throw WorldError.invalid(unavailable) }
            try Task.checkCancellation()
            guard let position = actions.prefix(cursor).lastIndex(where: { $0.contentID == effect.contentID }),
                !actions[(position + 1)..<cursor].contains(where: {
                    if case .player(let later) = $0 { return later.identity == action.identity }
                    return false
                })
            else { throw WorldError.invalid(unavailable) }
            let change = action.selectiveChange ?? action.change
            try await change(forward)
            await appendPlayer(
                PlayerAction(
                    label: direction.label(for: action.label), identity: action.identity, before: expected, after: replacement, snapshot: action.snapshot,
                    available: action.available, inspection: action.inspection, selectiveChange: nil,
                    change: { try await change(forward ? $0 : !$0) }, estimatedBytes: action.estimatedBytes,
                    compensation: HistoryCompensation(actionID: identifier, direction: direction)), in: document)
        }
    }

    package func travel(to target: Int, document: WorldDocument, id: UUID, changed: @MainActor (DocumentChange) async -> Void) async throws {
        guard !running, (0...actions.count).contains(target) else { return }
        running = true
        defer { running = false }
        try await validatePlayers(to: target)
        while cursor != target {
            try Task.checkCancellation()
            let forward = target > cursor
            let index = forward ? cursor : cursor - 1
            let action = actions[index]
            switch action {
            case .player(let action):
                try await action.change(forward)
                cursor += forward ? 1 : -1
            case .world:
                var destination = forward ? cursor + 1 : cursor - 1
                while destination != target {
                    let next = forward ? destination : destination - 1
                    guard actions[next].worldIndex != nil else { break }
                    destination += forward ? 1 : -1
                }
                let worldTarget = actions.prefix(destination).compactMap(\.worldIndex).last ?? baseWorldIndex
                let traversed = forward ? Array(actions[cursor..<destination]) : Array(actions[destination..<cursor].reversed())
                let retained = traversed.compactMap { action -> WorldSelection? in
                    guard case .world(let entry) = action, let id = entry.commandID else { return nil }
                    return selections[id]
                }
                let result = try await document.travel(to: worldTarget, id: id)
                cursor = destination
                if let selection = retained.last {
                    selection.restore(forward ? selection.after : selection.before)
                }
                if let replacement = retained.last(where: { $0.replacement != nil })?.replacement {
                    replacement.restore(replacement.clearInside)
                }
                await changed(result)
            }
        }
    }

    private func validatePlayers(to target: Int) async throws {
        let forward = target > cursor
        let indices = forward ? Array(cursor..<target) : Array((target..<cursor).reversed())
        var snapshots: [String: PlayerSnapshot] = [:]
        for index in indices {
            if case .player(let action) = actions[index] {
                guard action.available() else { throw WorldError.invalid("This player's document is no longer active. Nothing was changed.") }
                let expected = forward ? action.before : action.after
                let current: PlayerSnapshot?
                if let prepared = snapshots[action.identity] { current = prepared } else { current = try await action.snapshot(expected) }
                try Task.checkCancellation()
                guard action.available() else { throw WorldError.invalid("This player's document is no longer active. Nothing was changed.") }
                guard current == expected else {
                    throw WorldError.invalid(
                        "The player data changed after this move. Undo newer edits or reload the profile before retrying.")
                }
                snapshots[action.identity] = forward ? action.after : action.before
            }
        }
    }
}
