import Foundation

@MainActor package final class LatestTask {
    package typealias Ticket = OperationTicket

    private var current = Ticket(generation: 0)
    private var pending: (@MainActor (Ticket) async -> Void)?
    package private(set) var task: Task<Void,Never>?
    package var running: Bool { task != nil }
    package var generation: UInt64 { current.generation }

    package init() {}

    deinit { task?.cancel() }

    package func start(coalescing: Bool = false,_ operation: @escaping @MainActor (Ticket) async -> Void) {
        if coalescing,task != nil { pending = operation; return }
        cancel()
        let ticket = current
        task = Task { [weak self] in
            await operation(ticket)
            while let self,self.current == ticket,let next = self.pending {
                self.pending = nil
                await next(ticket)
            }
            if let self,self.current == ticket { self.task = nil }
        }
    }

    package func accepts(_ ticket: Ticket) -> Bool { current == ticket && !Task.isCancelled }

    package func cancel() {
        current = Ticket(generation: current.generation &+ 1)
        task?.cancel()
        task = nil
        pending = nil
    }

    package func wait() async { await task?.value }
}
