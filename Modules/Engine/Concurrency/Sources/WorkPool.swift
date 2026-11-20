import Foundation
import Synchronization

package final class WorkPool: Sendable {
    package static let inventory = WorkPool(name: "Inventory", count: 1, priority: .interactive)
    package static let graphics = WorkPool(name: "Graphics setup", count: 1, priority: .interactive)
    private let scheduler: WorkScheduler
    private let clientID: UUID
    package var outstanding: Int { scheduler.outstanding(clientID) }

    package init(name: String, count: Int, priority: WorkPriority = .foreground, scheduler: WorkScheduler = .shared) {
        precondition(count > 0)
        self.scheduler = scheduler
        clientID = scheduler.register(name: name, limit: count, priority: priority)
    }

    deinit { scheduler.retire(clientID) }

    package func run<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try await runCancellable { _ in try operation() }
    }

    package func runCancellable<T: Sendable>(_ operation: @escaping @Sendable (@Sendable () throws -> Void) throws -> T) async throws -> T {
        let workResult = WorkResult(operation)
        let jobID = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                guard workResult.attach(continuation) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if !scheduler.enqueue(client: clientID, id: jobID, cancelled: { workResult.isCancelled }, execute: { workResult.execute() }) {
                    workResult.finish(.failure(workResult.isCancelled ? CancellationError() : WorkSchedulingError.full))
                }
            }
        } onCancel: {
            workResult.cancel()
            scheduler.cancel(client: clientID, id: jobID)
        }
    }
}

private final class WorkResult<Value: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<Value, Error>?
        var operation: (@Sendable (@Sendable () throws -> Void) throws -> Value)?
    }
    private let state: Mutex<State>
    private let cancelled = Atomic(false)
    var isCancelled: Bool { cancelled.load(ordering: .acquiring) }

    init(_ operation: @escaping @Sendable (@Sendable () throws -> Void) throws -> Value) {
        state = Mutex(State(operation: operation))
    }

    func execute() -> WorkOutcome {
        let operationToRun = state.withLock { lockedState in
            let operationToRun = lockedState.operation
            lockedState.operation = nil
            return operationToRun
        }
        guard let operationToRun else { return .cancelled }
        do {
            if isCancelled { throw CancellationError() }
            finish(.success(try operationToRun { if self.isCancelled { throw CancellationError() } }))
            return .completed
        } catch {
            finish(.failure(error))
            return error is CancellationError ? .cancelled : .failed(error)
        }
    }

    func attach(_ continuation: CheckedContinuation<Value, Error>) -> Bool {
        state.withLock { lockedState in
            guard !isCancelled else { return false }
            lockedState.continuation = continuation
            return true
        }
    }

    func finish(_ result: Result<Value, Error>) {
        let continuation = state.withLock { lockedState in
            let continuation = lockedState.continuation
            lockedState.continuation = nil
            return continuation
        }
        continuation?.resume(with: result)
    }

    func cancel() {
        let continuation = state.withLock { lockedState in
            cancelled.store(true, ordering: .releasing)
            lockedState.operation = nil
            let continuation = lockedState.continuation
            lockedState.continuation = nil
            return continuation
        }
        continuation?.resume(throwing: CancellationError())
    }
}
