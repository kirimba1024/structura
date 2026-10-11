import Foundation

@MainActor package final class LatestTask {
    package struct Ticket: Equatable, Sendable {
        fileprivate let id = UUID()
        package let generation: UInt64
        package init(generation: UInt64) {
            self.generation = generation
        }
    }

    private var current = Ticket(generation: 0)
    package private(set) var task: Task<Void,Never>?
    package var running: Bool { task != nil }
    package var generation: UInt64 { current.generation }

    package init() {}

    deinit { task?.cancel() }

    package func start(_ operation: @escaping @MainActor (Ticket) async -> Void) {
        cancel()
        let ticket = current
        task = Task { [weak self] in
            await operation(ticket)
            if let self,self.current == ticket { self.task = nil }
        }
    }

    package func accepts(_ ticket: Ticket) -> Bool { current == ticket && !Task.isCancelled }

    package func cancel() {
        current = Ticket(generation: current.generation &+ 1)
        task?.cancel()
        task = nil
    }

    package func wait() async { await task?.value }
}
