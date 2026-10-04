import Foundation
import Synchronization

final class DeferredWork<Key: Hashable & Sendable>: Sendable {
    private struct Item: Sendable {
        let key: Key
        let bytes: Int
        let operation: @Sendable () -> Void
    }
    private struct State {
        var pending: [Item] = []
        var bytes = 0
        var active = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }
    private let state = Mutex(State())
    private let queue: DispatchQueue
    private let countLimit: Int
    private let byteLimit: Int

    init(name: String, countLimit: Int, byteLimit: Int) {
        queue = DispatchQueue(label: name, qos: .utility)
        self.countLimit = max(1, countLimit)
        self.byteLimit = max(1, byteLimit)
    }

    @discardableResult
    func enqueue(_ key: Key, bytes: Int = 1, preservingPending: Bool = false, operation: @escaping @Sendable () -> Void) -> Bool {
        guard bytes >= 0, bytes <= byteLimit else { return false }
        let accepted = state.withLock { state -> (Bool,Bool) in
            let existing = state.pending.firstIndex(where: { $0.key == key })
            let remainingBytes = state.bytes-(existing.map { state.pending[$0].bytes } ?? 0)
            let remainingCount = state.pending.count-(existing == nil ? 0 : 1)
            if preservingPending && (remainingCount >= countLimit || remainingBytes+bytes > byteLimit) { return (false,false) }
            if let index = existing {
                state.bytes -= state.pending.remove(at: index).bytes
            }
            while !state.pending.isEmpty && (state.pending.count >= countLimit || state.bytes + bytes > byteLimit) {
                state.bytes -= state.pending.removeFirst().bytes
            }
            state.pending.append(Item(key: key, bytes: bytes, operation: operation))
            state.bytes += bytes
            let start = !state.active
            state.active = true
            return (true,start)
        }
        if accepted.1 { queue.async { self.consume() } }
        return accepted.0
    }

    func cancelPending() {
        state.withLock {
            $0.pending.removeAll()
            $0.bytes = 0
        }
    }

    func waitUntilIdle() async {
        await withCheckedContinuation { continuation in
            let ready = state.withLock { state in
                if !state.active { return true }
                state.waiters.append(continuation)
                return false
            }
            if ready { continuation.resume() }
        }
    }

    private func consume() {
        while true {
            let (item, waiters) = state.withLock { state -> (Item?, [CheckedContinuation<Void, Never>]) in
                guard !state.pending.isEmpty else {
                    state.active = false
                    let waiters = state.waiters
                    state.waiters.removeAll()
                    return (nil, waiters)
                }
                let item = state.pending.removeFirst()
                state.bytes -= item.bytes
                return (item, [])
            }
            for waiter in waiters { waiter.resume() }
            guard let item else { return }
            item.operation()
        }
    }
}
