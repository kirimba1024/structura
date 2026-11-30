import Concurrency
import Foundation
import Observation
import WorldModel

@Observable @MainActor final class DocumentOpenRequest {
    private enum State {
        case preparing(String)
        case resolving(DocumentOpenFailure, stage: String)
        case failed(DocumentOpenFailure)
        case finished
    }

    let name: String
    let loading: LoadingProgress
    let displayedOver: ObjectIdentifier?
    private var state = State.preparing("Reading world…")
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var retrying: Task<Void, Never>?

    init(name: String, displayedOver: ObjectIdentifier? = nil) {
        self.name = name
        self.displayedOver = displayedOver
        loading = LoadingProgress(name: name, step: LoadingStep(title: "Reading world"))
    }

    convenience init(failure: DocumentOpenFailure) {
        self.init(name: failure.name)
        state = .failed(failure)
        loading.finish(.failed)
    }

    var stage: String? {
        switch state {
        case .preparing(let stage), .resolving(_, let stage): stage
        case .failed, .finished: nil
        }
    }

    var failure: DocumentOpenFailure? {
        switch state {
        case .resolving(let failure, _), .failed(let failure): failure
        case .preparing, .finished: nil
        }
    }

    func start(_ operation: @escaping @MainActor () async -> Void) {
        task = Task {
            await operation()
            finishPreparation()
        }
    }

    func update(_ step: LoadingStep) {
        guard case .preparing = state else { return }
        state = .preparing(step.title + "…")
        loading.update(step)
    }

    func fail(_ failure: DocumentOpenFailure) {
        guard case .preparing(let stage) = state else { return }
        state = .resolving(failure, stage: stage)
    }

    func finishPreparation() {
        switch state {
        case .preparing: state = .finished
        case .resolving(let failure, _): state = .failed(failure)
        case .failed, .finished: break
        }
    }

    func retry(after confirmation: @escaping @MainActor () async -> Bool) {
        guard let failure, retrying == nil else { return }
        retrying = Task {
            defer { retrying = nil }
            guard await confirmation(), !Task.isCancelled, self.failure?.id == failure.id else { return }
            failure.retry()
        }
    }

    func dismissFailure() {
        retrying?.cancel()
        switch state {
        case .resolving(_, let stage): state = .preparing(stage)
        case .failed: state = .finished
        case .preparing, .finished: break
        }
    }

    @discardableResult func cancel() -> Task<Void, Never>? {
        task?.cancel()
        retrying?.cancel()
        finishPreparation()
        return task
    }

    func wait() async { await task?.value }
    func waitForRetry() async { await retrying?.value }
}

struct DocumentOpenFailure: LocalizedError {
    enum Recovery: Sendable {
        case document(replacingRecentWorld: URL?)
        case structure
    }

    let id = UUID()
    let name: String
    let message: String
    let details: String
    var recovery: Recovery
    var retry: @MainActor @Sendable () -> Void
    var errorDescription: String? { message }

    init(
        name: String, error: Error, recovery: Recovery = .document(replacingRecentWorld: nil), retry: @escaping @MainActor @Sendable () -> Void
    ) {
        self.name = name
        self.details = error.localizedDescription
        self.recovery = recovery
        self.retry = retry
        if let error = error as? CocoaError {
            switch error.code {
            case .fileNoSuchFile, .fileReadNoSuchFile:
                message = "This file or folder is no longer available. Choose its current location."
            case .fileReadNoPermission:
                message = "Structura cannot read this file or folder. Check its permissions, then choose it again."
            case .fileReadCorruptFile:
                message = "This file is incomplete or damaged. Try another copy."
            default: message = details
            }
        } else if let error = error as? WorldError {
            switch error {
            case .notGenerated:
                message = "The starting area has not finished generating. Open it in Minecraft, let it finish, then try again."
            case .invalidNBTRoot:
                message = "This file does not contain readable Minecraft data. Check its format or choose another copy."
            case .unsupportedStructureFormat:
                message = "This file is not a supported Minecraft structure. Check its format or choose another file."
            case .truncatedBinaryData, .trailingNBTBytes:
                message = "The Minecraft data in this file is incomplete or damaged. Try another copy."
            case .invalid(let reason): message = reason
            }
        } else {
            message = details
        }
    }
}
