import Foundation

@MainActor package struct EditorHistoryChange {
    package let key: String
    package let label: String
    package let estimatedBytes: Int
    package let affectsPlayers: Bool
    private let matches: @MainActor (Bool) -> Bool
    private let restore: @MainActor (Bool) -> Void
    private let players: @MainActor (Bool) -> [String: String]
    private let reverse: @MainActor () -> Self
    private let rebase: @MainActor () -> Self?

    package init<Value: Equatable>(
        key: String, label: String, before: Value, after: Value, estimatedBytes: Int = 512,
        read: @escaping @MainActor () -> Value?, write: @escaping @MainActor (Value) -> Void,
        playerTexts: @escaping @MainActor (Value) -> [String: String] = { _ in [:] }, affectsPlayers: Bool = false
    ) {
        self.key = key
        self.label = label
        self.estimatedBytes = max(0, estimatedBytes)
        self.affectsPlayers = affectsPlayers || !playerTexts(before).isEmpty || !playerTexts(after).isEmpty
        matches = { forward in read().map { $0 == (forward ? before : after) } ?? false }
        restore = { forward in write(forward ? after : before) }
        players = { forward in playerTexts(forward ? after : before) }
        reverse = {
            Self(
                key: key, label: label, before: after, after: before, estimatedBytes: estimatedBytes, read: read, write: write, playerTexts: playerTexts,
                affectsPlayers: affectsPlayers)
        }
        rebase = {
            read().map {
                Self(
                    key: key, label: label, before: $0, after: after, estimatedBytes: estimatedBytes, read: read, write: write, playerTexts: playerTexts,
                    affectsPlayers: affectsPlayers)
            }
        }
    }

    package func matchesCurrent(forward: Bool) -> Bool { matches(forward) }
    package func apply(forward: Bool) { restore(forward) }
    package func playerTexts(forward: Bool) -> [String: String] { players(forward) }
    package func rebasedBefore() -> Self? { rebase() }
    package var reversed: Self { reverse() }
}

@MainActor package protocol EditorHistoryRecording: AnyObject {
    var isPending: Bool { get }
    func flush()
    func rebase()
}
