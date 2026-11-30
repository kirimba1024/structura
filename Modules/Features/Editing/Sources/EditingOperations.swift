import Diagnostics
import Document
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class EditingOperations {
    @Observable @MainActor package final class ChangeResult {
        private var result: Result<UInt64?, Error>?
        @ObservationIgnored private var waiters: [CheckedContinuation<Void, Error>] = []

        package var isApplying: Bool { result == nil }
        package var acceptedRevision: UInt64? {
            if case .success(let revision)? = result { return revision }
            return nil
        }

        package func waitForSave() async throws {
            do {
                if let result {
                    _ = try result.get()
                } else {
                    try await withCheckedThrowingContinuation { waiters.append($0) }
                }
            } catch {
                throw WorldError.invalid("Save was not started because the edit did not complete. Review the edit and choose Save again.")
            }
        }

        fileprivate func finish(_ result: Result<UInt64?, Error>) {
            self.result = result
            let pending = waiters
            waiters = []
            for waiter in pending { waiter.resume(with: result.map { _ in () }) }
        }
    }

    package enum Kind { case preparation, change, history }
    package enum FileKind { case preparation, write }
    package struct Active {
        package let id: UUID
        package let kind: Kind
        package init(id: UUID, kind: Kind) {
            self.id = id
            self.kind = kind
        }
    }

    private struct FileOperation {
        let id: UUID?
        let kind: FileKind
        let task: Task<Void, Never>
    }

    package private(set) var active: Active?
    package var fileBusy: Bool { file != nil }
    package private(set) var retired = false
    private let document: WorldDocument
    package weak var issues: (any IssueSink)?
    private var action: Task<Void, Never>?
    private var actionID: UUID?
    private var changeResult: ChangeResult?
    private var file: FileOperation?
    private var saves = 0
    private var saveWaiters: [CheckedContinuation<Void, Never>] = []

    package init(document: WorldDocument) { self.document = document }

    package var diagnosticID: String? { (active?.id ?? actionID ?? file?.id)?.uuidString }

    package var busy: Bool { active != nil || retired }
    package var preparing: Bool { active?.kind == .preparation }
    package var preparingFile: Bool { file?.kind == .preparation }
    package var hasAcceptedWrites: Bool { file?.kind == .write || saves > 0 }
    package var currentChange: ChangeResult? { changeResult }

    package func beginSave() { saves += 1 }

    package func finishSave() {
        saves -= 1
        guard saves == 0 else { return }
        let waiters = saveWaiters
        saveWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    package func waitForAcceptedWrites() async {
        if file?.kind == .write { await file?.task.value }
        if saves > 0 { await withCheckedContinuation { saveWaiters.append($0) } }
    }

    package func start<Value: Sendable>(
        kind: Kind, command: String = "Edit", screen: String = "World", revision: UInt64? = nil,
        work: @escaping @Sendable (WorldDocument, UUID) async throws -> Value,
        recordChange: @escaping @MainActor (Value) -> UInt64? = { _ in nil },
        completed: @escaping @MainActor (Result<Value, Error>) async -> Void
    ) {
        guard !busy else { return }
        let precedingWrite = kind == .change && file?.kind == .write ? file?.task : nil
        let id = UUID()
        active = Active(id: id, kind: kind)
        actionID = id
        let change = kind == .change ? ChangeResult() : nil
        changeResult = change
        let activity = issues?.beginActivity(command: command, screen: screen, revision: revision)
        let issues = issues
        action = Task {
            defer {
                issues?.endActivity(activity)
                if active?.id == id { active = nil }
                if actionID == id {
                    action = nil
                    actionID = nil
                    changeResult = nil
                }
            }
            let result: Result<Value, Error>
            do {
                await precedingWrite?.value
                try Task.checkCancellation()
                let value = try await work(document, id)
                if kind == .preparation { try Task.checkCancellation() }
                result = .success(value)
            } catch { result = .failure(error) }
            if let change {
                change.finish(result.map { !retired && active?.id == id ? recordChange($0) : nil })
            }
            guard !retired, active?.id == id else { return }
            if kind != .change { active = nil }
            await completed(result)
        }
    }

    package func startFile(
        kind: FileKind = .write, afterChange: Bool = false, diagnostics: Bool = false, command: String = "File operation", screen: String = "World",
        revision: UInt64? = nil, work: @escaping @MainActor () async throws -> Void, completed: @escaping @MainActor (Error?) -> Void
    ) {
        let preceding = afterChange && kind == .write && active?.kind == .change ? changeResult : nil
        guard !retired, !fileBusy, !busy || preceding != nil else { return }
        let id = diagnostics ? UUID() : nil
        let activity = issues?.beginActivity(command: command, screen: screen, revision: revision)
        let issues = issues
        let task = Task {
            defer {
                issues?.endActivity(activity)
                file = nil
            }
            do {
                try await preceding?.waitForSave()
                try Task.checkCancellation()
                try await work()
                if kind == .preparation { try Task.checkCancellation() }
                if !retired { completed(nil) }
            } catch { if !retired { completed(error) } }
        }
        file = FileOperation(id: id, kind: kind, task: task)
    }

    package func cancelPreparation() {
        if preparing { action?.cancel() }
        if preparingFile { file?.task.cancel() }
    }

    package func cancelHistory() -> UUID? {
        guard let active, active.kind == .history else { return nil }
        action?.cancel()
        return active.id
    }

    package func cancel(_ id: UUID) async -> Bool {
        guard active?.id == id else { return false }
        action?.cancel()
        if preparing { return true }
        return await document.cancel(id)
    }

    package func waitForAction() async {
        while let action { await action.value }
    }

    package func waitForDataChange() async {
        await file?.task.value
        await waitForAction()
    }

    package func settle() async {
        if let active { _ = await cancel(active.id) }
        await waitForAction()
        await file?.task.value
    }

    package func settleAcceptedChanges(preservingChange: Bool = false) async {
        if active?.kind == .history { await action?.value }
        if let active, !preservingChange || active.kind != .change { _ = await cancel(active.id) }
        await document.waitForOperation()
        await waitForAcceptedWrites()
    }

    package func retire() {
        retired = true
        action?.cancel()
        if preparingFile { file?.task.cancel() }
    }
}
