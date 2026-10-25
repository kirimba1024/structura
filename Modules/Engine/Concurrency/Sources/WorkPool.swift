import Foundation
import Synchronization

package final class WorkPool: Sendable {
    package static let inventory = WorkPool(name: "Inventory",count: 1,priority: .interactive)
    package static let graphics = WorkPool(name: "Graphics setup",count: 1,priority: .interactive)
    private let scheduler: WorkScheduler
    private let client: UUID
    package var outstanding: Int { scheduler.outstanding(client) }

    package init(name: String,count: Int,priority: WorkPriority = .foreground,scheduler: WorkScheduler = .shared) {
        precondition(count > 0)
        self.scheduler = scheduler
        client = scheduler.register(name: name,limit: count,priority: priority)
    }

    deinit { scheduler.retire(client) }

    package func run<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try await runCancellable { _ in try operation() }
    }

    package func runCancellable<T: Sendable>(_ operation: @escaping @Sendable (@Sendable () throws -> Void) throws -> T) async throws -> T {
        let result = WorkResult(operation),id = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                guard result.attach(continuation) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if !scheduler.enqueue(client: client,id: id,cancelled: { result.isCancelled },execute: { result.execute() }) {
                    result.finish(.failure(result.isCancelled ? CancellationError() : WorkSchedulingError.full))
                }
            }
        } onCancel: {
            result.cancel()
            scheduler.cancel(client: client,id: id)
        }
    }
}

private final class WorkResult<Value: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<Value,Error>?
        var operation: (@Sendable (@Sendable () throws -> Void) throws -> Value)?
    }
    private let state: Mutex<State>
    private let cancelled = Atomic(false)
    var isCancelled: Bool { cancelled.load(ordering: .acquiring) }

    init(_ operation: @escaping @Sendable (@Sendable () throws -> Void) throws -> Value) {
        state = Mutex(State(operation: operation))
    }

    func execute() -> WorkOutcome {
        let operation = state.withLock {
            let operation = $0.operation
            $0.operation = nil
            return operation
        }
        guard let operation else { return .cancelled }
        do {
            if isCancelled { throw CancellationError() }
            finish(.success(try operation { if self.isCancelled { throw CancellationError() } }))
            return .completed
        } catch {
            finish(.failure(error))
            return error is CancellationError ? .cancelled : .failed
        }
    }

    func attach(_ continuation: CheckedContinuation<Value,Error>) -> Bool {
        state.withLock {
            guard !isCancelled else { return false }
            $0.continuation = continuation
            return true
        }
    }

    func finish(_ result: Result<Value,Error>) {
        let continuation = state.withLock {
            let continuation = $0.continuation
            $0.continuation = nil
            return continuation
        }
        continuation?.resume(with: result)
    }

    func cancel() {
        let continuation = state.withLock {
            cancelled.store(true,ordering: .releasing)
            $0.operation = nil
            let continuation = $0.continuation
            $0.continuation = nil
            return continuation
        }
        continuation?.resume(throwing: CancellationError())
    }
}
