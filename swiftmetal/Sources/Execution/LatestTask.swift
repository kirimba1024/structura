import Foundation

@MainActor final class LatestTask {
    struct Ticket: Equatable, Sendable {
        fileprivate let id = UUID()
    }

    private var current = Ticket()
    private(set) var task: Task<Void,Never>?
    var running: Bool { task != nil }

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
        current = Ticket()
        task?.cancel()
        task = nil
    }

    func wait() async { await task?.value }
}
