import Foundation

@MainActor package final class LatestTask {
    package typealias Ticket = OperationTicket

    private var currentTicket = Ticket(generation: 0)
    private var pendingOperation: (@MainActor (Ticket) async -> Void)?
    private var continuationsByID: [UUID: CheckedContinuation<Void, Error>] = [:]
    package private(set) var task: Task<Void, Never>?
    package var running: Bool { task != nil }
    package var generation: UInt64 { currentTicket.generation }

    package init() {}

    deinit { task?.cancel() }

    package func start(coalescing: Bool = false, _ operation: @escaping @MainActor (Ticket) async -> Void) {
        if coalescing, task != nil {
            pendingOperation = operation
            return
        }
        cancel()
        let ticket = currentTicket
        task = Task { [weak self] in
            await operation(ticket)
            while let self, self.currentTicket == ticket, let queuedOperation = self.pendingOperation {
                self.pendingOperation = nil
                await queuedOperation(ticket)
            }
            if let self, self.currentTicket == ticket {
                self.task = nil
                self.resumeWaiters(.success(()))
            }
        }
    }

    package func accepts(_ ticket: Ticket) -> Bool { currentTicket == ticket && !Task.isCancelled }

    package func cancel() {
        currentTicket = Ticket(generation: currentTicket.generation &+ 1)
        task?.cancel()
        task = nil
        pendingOperation = nil
        resumeWaiters(.failure(CancellationError()))
    }

    package func wait() async { await task?.value }

    package func waitCancellable() async throws {
        try Task.checkCancellation()
        guard task != nil else { return }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in continuationsByID[waiterID] = continuation }
        } onCancel: {
            Task { @MainActor [weak self] in self?.continuationsByID.removeValue(forKey: waiterID)?.resume(throwing: CancellationError()) }
        }
        try Task.checkCancellation()
    }

    private func resumeWaiters(_ result: Result<Void, Error>) {
        let continuationsToResume = continuationsByID.values
        continuationsByID = [:]
        for continuation in continuationsToResume { continuation.resume(with: result) }
    }
}
