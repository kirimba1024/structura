import Foundation

@MainActor final class LatestTask {
    struct Ticket: Equatable, Sendable {
        fileprivate let id = UUID()
        let generation: UInt64
    }

    private var current = Ticket(generation: 0)
    private(set) var task: Task<Void,Never>?
    var running: Bool { task != nil }
    var generation: UInt64 { current.generation }

    deinit { task?.cancel() }

    func start(_ operation: @escaping @MainActor (Ticket) async -> Void) {
        cancel()
        let ticket = current
        task = Task { [weak self] in
            await operation(ticket)
            if let self,self.current == ticket { self.task = nil }
        }
    }

    func accepts(_ ticket: Ticket) -> Bool { current == ticket && !Task.isCancelled }

    func cancel() {
        current = Ticket(generation: current.generation &+ 1)
        task?.cancel()
        task = nil
    }

    func wait() async { await task?.value }
}
