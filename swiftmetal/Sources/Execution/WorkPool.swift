import Foundation
import Synchronization

final class WorkPool: Sendable {
    private let queue: OperationQueue
    var outstanding: Int { queue.operationCount }

    init(name: String, count: Int) {
        queue = OperationQueue()
        queue.name = name
        queue.maxConcurrentOperationCount = count
        queue.qualityOfService = .userInitiated
    }

    func run<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try await runCancellable { _ in try operation() }
    }

    func runCancellable<T: Sendable>(_ operation: @escaping @Sendable (@Sendable () throws -> Void) throws -> T) async throws -> T {
        let result = WorkResult(operation)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                guard result.attach(continuation) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                queue.addOperation { result.execute() }
            }
        } onCancel: { result.cancel() }
    }
}

private final class WorkResult<Value: Sendable>: Sendable {
    private struct State {
        var cancelled = false
        var continuation: CheckedContinuation<Value,Error>?
        var operation: (@Sendable (@Sendable () throws -> Void) throws -> Value)?
    }
    private let state: Mutex<State>
    var isCancelled: Bool { state.withLock { $0.cancelled } }

    init(_ operation: @escaping @Sendable (@Sendable () throws -> Void) throws -> Value) {
        state = Mutex(State(operation: operation))
    }

    func execute() {
        let operation = state.withLock {
            let operation = $0.operation
            $0.operation = nil
            return operation
        }
        guard let operation else { return }
        finish(Result {
            if isCancelled { throw CancellationError() }
            return try operation { if self.isCancelled { throw CancellationError() } }
        })
    }

    func attach(_ continuation: CheckedContinuation<Value,Error>) -> Bool {
        state.withLock {
            guard !$0.cancelled else { return false }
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
            $0.cancelled = true
            $0.operation = nil
            let continuation = $0.continuation
            $0.continuation = nil
            return continuation
        }
        continuation?.resume(throwing: CancellationError())
    }
}
