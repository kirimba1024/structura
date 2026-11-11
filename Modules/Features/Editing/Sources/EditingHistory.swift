import Document
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class EditingHistory {
    package init() {}

    private struct EditorAction {
        var identifier = UUID()
        let label: String
        let changes: [EditorHistoryChange]
    }

    private struct PlayerAction {
        let identifier = UUID()
        let label: String
        let identity: String
        let before: String
        let after: String
        let snapshot: @MainActor () -> String?
        let available: @MainActor () -> Bool
        let inspection: (@MainActor (String) async throws -> WorldEntity)?
        let selectiveChange: (@MainActor (Bool) async throws -> Void)?
        let change: @MainActor (Bool) async throws -> Void
    }

    private enum Action {
        case world(HistoryEntry)
        case player(PlayerAction)
        case editor(EditorAction)

        var label: String {
            switch self {
            case .world(let entry): entry.label
            case .player(let action): action.label
            case .editor(let action): action.label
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
            case .editor: nil
            }
        }
    }

    private static let byteLimit = 256 << 20
    private var actions: [Action] = []
    private struct WorldSelection {
        let before: EditingSelectionModel.Snapshot
        let after: EditingSelectionModel.Snapshot
        let restore: @MainActor (EditingSelectionModel.Snapshot) -> Void
        let estimatedBytes: Int
    }
    private var selections: [UUID: WorldSelection] = [:]
    private var editorStates: [UUID: [EditorHistoryChange]] = [:]
    private var baseWorldIndex = 0
    package private(set) var recordingEpoch: UInt64 = 0
    package var currentWorldCursor: Int { world.cursor }
    package var currentContentCommand: UUID? {
        for action in actions.prefix(cursor).reversed() {
            if let id = action.contentID { return id }
        }
        return nil
    }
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
            let commandID: UUID?
            switch action {
            case .world(let entry): commandID = entry.commandID
            case .player(let action): commandID = action.identifier
            case .editor(let action): commandID = action.identifier
            }
            let canInspect: Bool
            switch action {
            case .world(let entry): canInspect = entry.canInspect
            case .player(let action): canInspect = action.inspection != nil
            case .editor: canInspect = false
            }
            return HistoryEntry(
                index: offset + 1, label: action.label, changedBlocks: blocks, commandID: commandID, countsBlocks: countsBlocks, canInspect: canInspect)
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
        editorStates = [:]
        baseWorldIndex = 0
        world = history
        recordingEpoch &+= 1
        trim()
    }

    package func reconcile(_ history: DocumentHistory) {
        defer { world = history }
        let retained = Set(history.entries.compactMap(\.commandID))
        selections = selections.filter { retained.contains($0.key) }
        let players = Set(actions.compactMap { action -> UUID? in if case .player(let player) = action { player.identifier } else { nil } })
        editorStates = editorStates.filter { retained.contains($0.key) || players.contains($0.key) }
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
        before: EditingSelectionModel.Snapshot, after: EditingSelectionModel.Snapshot,
        restore: @escaping @MainActor (EditingSelectionModel.Snapshot) -> Void
    ) -> Bool {
        guard let command = world.entries.first(where: { $0.index == world.cursor })?.commandID,
            let action = actions.prefix(cursor).first(where: { $0.contentID == command })
        else { return false }
        let bytes = editorHistorySelectionBytes(before) + editorHistorySelectionBytes(after)
        guard cost(action) - (selections[command]?.estimatedBytes ?? 0) + bytes <= Self.byteLimit else { return false }
        selections[command] = WorldSelection(before: before, after: after, restore: restore, estimatedBytes: bytes)
        trim()
        return true
    }

    package func recordPlayer(
        _ label: String, identity: String, before: String, after: String, snapshot: @escaping @MainActor () -> String?,
        available: @escaping @MainActor () -> Bool = { true },
        inspection: (@MainActor (String) async throws -> WorldEntity)? = nil, selectiveChange: (@MainActor (Bool) async throws -> Void)? = nil,
        change: @escaping @MainActor (Bool) async throws -> Void
    ) {
        actions = Array(actions.prefix(cursor))
        actions.append(
            .player(
                PlayerAction(
                    label: label, identity: identity, before: before, after: after, snapshot: snapshot, available: available, inspection: inspection,
                    selectiveChange: selectiveChange, change: change)))
        cursor = actions.count
        trim()
    }

    @discardableResult package func recordEditor(_ changes: [EditorHistoryChange], label: String? = nil, preservingRedo: Bool = false) -> Bool {
        guard !running, !changes.isEmpty else { return true }
        guard changes.reduce(0, { $0 + $1.estimatedBytes }) <= Self.byteLimit else { return false }
        let added = EditorAction(label: label ?? changes[0].label, changes: changes)
        if preservingRedo {
            actions.insert(.editor(added), at: cursor)
            cursor += 1
            var pending = Set(changes.map(\.key))
            for index in cursor..<actions.count where !pending.isEmpty {
                let updated = self.changes(actions[index]).map { change in
                    pending.remove(change.key) == nil ? change : change.rebasedBefore() ?? change
                }
                switch actions[index] {
                case .editor(var action):
                    action = EditorAction(identifier: action.identifier, label: action.label, changes: updated)
                    actions[index] = .editor(action)
                case .world(let entry): if let id = entry.commandID { editorStates[id] = updated }
                case .player(let action): editorStates[action.identifier] = updated
                }
            }
        } else {
            actions = Array(actions.prefix(cursor))
            actions.append(.editor(added))
            cursor = actions.count
        }
        trim()
        return true
    }

    @discardableResult package func recordEditorState(_ changes: [EditorHistoryChange], for command: UUID) -> Bool {
        guard !changes.isEmpty else { return true }
        guard let action = actions.prefix(cursor).first(where: { $0.contentID == command }),
            cost(action) - self.changes(action).reduce(0, { $0 + $1.estimatedBytes }) + changes.reduce(0, { $0 + $1.estimatedBytes }) <= Self.byteLimit
        else { return false }
        editorStates[command] = changes
        trim()
        return true
    }

    private func changes(_ action: Action) -> [EditorHistoryChange] {
        switch action {
        case .editor(let action): action.changes
        case .world(let entry): entry.commandID.flatMap { editorStates[$0] } ?? []
        case .player(let action): editorStates[action.identifier] ?? []
        }
    }

    private func cost(_ action: Action) -> Int {
        var state = changes(action).reduce(0) { $0 + $1.estimatedBytes }
        if case .world(let entry) = action, let id = entry.commandID { state += selections[id]?.estimatedBytes ?? 0 }
        if case .player(let player) = action { state += player.before.utf8.count + player.after.utf8.count }
        return state
    }

    private func releaseUnreachableStates() {
        let retained = Set(actions.compactMap(\.contentID))
        selections = selections.filter { retained.contains($0.key) }
        editorStates = editorStates.filter { retained.contains($0.key) }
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

    package func discardPlayerActions() {
        let previous = cursor
        cursor = 0
        actions = actions.enumerated().compactMap { index, action in
            let kept: Action
            switch action {
            case .player: return nil
            case .editor(let value):
                let changes = value.changes.filter { !$0.affectsPlayers }
                guard !changes.isEmpty else { return nil }
                kept = .editor(EditorAction(identifier: value.identifier, label: value.label, changes: changes))
            case .world: kept = action
            }
            if index < previous { cursor += 1 }
            return kept
        }
        let commands = Set(actions.compactMap { action -> UUID? in if case .world(let entry) = action { entry.commandID } else { nil } })
        editorStates = editorStates.filter { commands.contains($0.key) }.mapValues { $0.filter { !$0.affectsPlayers } }
        releaseUnreachableStates()
        recordingEpoch &+= 1
    }

    package func worldCommand(_ entry: HistoryEntry) -> UUID? {
        guard let identifier = entry.commandID else { return nil }
        return actions.compactMap { action -> UUID? in
            if case .world(let value) = action, value.commandID == identifier { return identifier }
            return nil
        }.first
    }

    package func inspectPlayer(_ entry: HistoryEntry) async throws -> (WorldEntity, WorldEntity)? {
        guard let identifier = entry.commandID else { return nil }
        for action in actions {
            guard case .player(let value) = action, value.identifier == identifier, let inspect = value.inspection else { continue }
            return (try await inspect(value.before), try await inspect(value.after))
        }
        return nil
    }

    package func undoOnly(_ entry: HistoryEntry, document: WorldDocument, id: UUID, changed: @MainActor (DocumentChange) async -> Void) async throws {
        guard !running, let identifier = entry.commandID, let index = presentation.entries.firstIndex(where: { $0.commandID == identifier }), index < cursor
        else {
            throw WorldError.invalid("Choose an applied action that is still in history")
        }
        let selected = actions[index]
        if case .player(let action) = selected {
            guard action.available(), action.snapshot() == action.after,
                !actions[(index + 1)..<cursor].contains(where: {
                    if case .player(let later) = $0 { return later.identity == action.identity }
                    return false
                })
            else { throw WorldError.invalid("Cannot undo only this action: this player has later changes or pending input. Nothing was changed") }
        }
        if case .editor(let action) = selected {
            let keys = Set(action.changes.map(\.key))
            guard action.changes.allSatisfy({ $0.matchesCurrent(forward: false) }),
                !actions[(index + 1)..<cursor].contains(where: { !keys.isDisjoint(with: changes($0).map(\.key)) })
            else { throw WorldError.invalid("Cannot undo only this action: these editor settings have later changes. Nothing was changed") }
        }
        running = true
        defer { running = false }
        try Task.checkCancellation()
        switch selected {
        case .world:
            let revision = await document.revision
            let result = try await document.undoOnly(identifier, revision: revision, id: id)
            let next = await document.history()
            guard let added = next.entries.last else { preconditionFailure("Accepted inverse is missing from history") }
            actions = Array(actions.prefix(cursor)) + [.world(added)]
            cursor = actions.count
            world = next
            trim()
            await changed(result)
        case .player(let action):
            let reverse = action.selectiveChange ?? action.change
            try await reverse(false)
            recordPlayer(
                "Undo \(action.label) only", identity: action.identity, before: action.after, after: action.before, snapshot: action.snapshot,
                available: action.available, inspection: action.inspection
            ) { forward in
                try await reverse(!forward)
            }
        case .editor(let action):
            for change in action.changes { change.apply(forward: false) }
            actions = Array(actions.prefix(cursor))
            actions.append(.editor(EditorAction(label: "Undo \(action.label) only", changes: action.changes.map(\.reversed))))
            cursor = actions.count
            trim()
        }
    }

    package func travel(to target: Int, document: WorldDocument, id: UUID, changed: @MainActor (DocumentChange) async -> Void) async throws {
        guard !running, (0...actions.count).contains(target) else { return }
        try validatePlayers(to: target)
        try validateEditorChanges(to: target)
        running = true
        defer { running = false }
        while cursor != target {
            try Task.checkCancellation()
            let forward = target > cursor
            let index = forward ? cursor : cursor - 1
            let action = actions[index]
            switch action {
            case .editor(let action):
                for change in action.changes { change.apply(forward: forward) }
                cursor += forward ? 1 : -1
            case .player(let action):
                try await action.change(forward)
                for change in changes(.player(action)) { change.apply(forward: forward) }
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
                let selection = traversed.compactMap { action -> WorldSelection? in
                    guard case .world(let entry) = action, let id = entry.commandID else { return nil }
                    return selections[id]
                }.last
                let result = try await document.travel(to: worldTarget, id: id)
                cursor = destination
                if let selection { selection.restore(forward ? selection.after : selection.before) }
                await changed(result)
                for action in traversed {
                    let values = changes(action)
                    for change in values { change.apply(forward: forward) }
                }
            }
        }
    }

    private func validateEditorChanges(to target: Int) throws {
        let forward = target > cursor
        let indices = forward ? Array(cursor..<target) : Array((target..<cursor).reversed())
        var checked = Set<String>()
        for index in indices {
            for change in changes(actions[index]) where checked.insert(change.key).inserted {
                guard change.matchesCurrent(forward: forward) else {
                    throw WorldError.invalid("The editor state changed outside this history. Finish the current input before using Undo or Redo.")
                }
            }
        }
    }

    private func validatePlayers(to target: Int) throws {
        let forward = target > cursor
        let indices = forward ? Array(cursor..<target) : Array((target..<cursor).reversed())
        var snapshots: [String: String] = [:]
        for index in indices {
            if case .player(let action) = actions[index] {
                guard action.available() else { throw WorldError.invalid("This player's document is no longer active. Nothing was changed.") }
                let current = snapshots[action.identity] ?? action.snapshot()
                guard current == (forward ? action.before : action.after) else {
                    throw WorldError.invalid(
                        "The player draft changed after this move. History was kept unchanged; finish these changes or use Discard drafts and reload.")
                }
                snapshots[action.identity] = forward ? action.after : action.before
            }
            for change in changes(actions[index]) { snapshots.merge(change.playerTexts(forward: forward)) { _, next in next } }
        }
    }
}
