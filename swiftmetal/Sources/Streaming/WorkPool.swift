import Foundation
import Synchronization

final class WorkPool: Sendable {
    private let queue: OperationQueue

    init(name: String, count: Int) {
        queue = OperationQueue()
        queue.name = name
        queue.maxConcurrentOperationCount = count
        queue.qualityOfService = .userInitiated
    }

    func run<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        let result = WorkResult<T>()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                guard result.attach(continuation) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                queue.addOperation {
                    guard !result.isCancelled else { return }
                    result.finish(Result { try operation() })
                }
            }
        } onCancel: { result.cancel() }
    }
}

private final class WorkResult<Value: Sendable>: Sendable {
    private struct State {
        var cancelled = false
        var continuation: CheckedContinuation<Value,Error>?
    }
    private let state = Mutex(State())
    var isCancelled: Bool { state.withLock { $0.cancelled } }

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
            let continuation = $0.continuation
            $0.continuation = nil
            return continuation
        }
        continuation?.resume(throwing: CancellationError())
    }
}
