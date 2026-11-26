import Foundation
import Synchronization
import WorldModel

package final class WorldAtlasDemandSource: Sendable {
    private struct State {
        var value: WorldAtlasDemand?
        var revision: UInt64 = 0
        var closed = false
        var pending = Data()
        var waiter: CheckedContinuation<UInt64?, Never>?
    }
    private let state = Mutex(State())

    package init() {}
    package var current: WorldAtlasDemand? { state.withLock { $0.value } }
    package var revision: UInt64 { state.withLock { $0.revision } }
    package var snapshot: (revision: UInt64, value: WorldAtlasDemand?) { state.withLock { ($0.revision, $0.value) } }

    package func update(_ value: WorldAtlasDemand) throws {
        try value.validate()
        let result = state.withLock { state -> (CheckedContinuation<UInt64?, Never>?, UInt64)? in
            guard !state.closed, state.value != value else { return nil }
            state.value = value
            state.revision &+= 1
            let waiter = state.waiter
            state.waiter = nil
            return (waiter, state.revision)
        }
        if let result { result.0?.resume(returning: result.1) }
    }

    package func wait(after revision: UInt64) async -> UInt64? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let ready = state.withLock { state -> (Bool, UInt64?) in
                    if state.closed { return (true, nil) }
                    if state.revision != revision { return (true, state.revision) }
                    state.waiter = continuation
                    return (false, nil)
                }
                if ready.0 { continuation.resume(returning: ready.1) }
            }
        } onCancel: {
            self.close()
        }
    }

    package func close() {
        let waiter = state.withLock {
            $0.closed = true
            let waiter = $0.waiter
            $0.waiter = nil
            return waiter
        }
        waiter?.resume(returning: nil)
    }

    func attach(_ file: FileHandle) {
        file.readabilityHandler = { [self] file in
            do {
                guard let data = try file.read(upToCount: 8192), !data.isEmpty else {
                    file.readabilityHandler = nil
                    close()
                    return
                }
                let lines = try state.withLock { state in
                    state.pending.append(data)
                    guard state.pending.count <= 65_536 else { throw WorldError.invalid("Atlas viewport requests exceed their input limit") }
                    var lines: [Data] = []
                    while let end = state.pending.firstIndex(of: 10) {
                        lines.append(Data(state.pending[..<end]))
                        state.pending.removeSubrange(...end)
                    }
                    return lines
                }
                for line in lines { try update(JSONDecoder().decode(WorldAtlasDemand.self, from: line)) }
            } catch {
                file.readabilityHandler = nil
                close()
            }
        }
    }
}
