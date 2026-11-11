import Diagnostics
import Document
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class EditingOperations {
    @MainActor private final class ChangeResult {
        private var result: Result<Void, Error>?
        private var waiter: CheckedContinuation<Void, Error>?

        func wait() async throws {
            if let result {
                try result.get()
                return
            }
            try await withCheckedThrowingContinuation { waiter = $0 }
        }

        func finish<Value>(_ value: Result<Value, Error>) {
            let result = value.map { _ in () }
            self.result = result
            waiter?.resume(with: result)
            waiter = nil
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

    package private(set) var active: Active?
    package private(set) var fileBusy = false
    package private(set) var retired = false
    private let document: WorldDocument
    package weak var issues: (any IssueSink)?
    private var action: Task<Void, Never>?
    private var actionID: UUID?
    private var changeResult: ChangeResult?
    private var fileID: UUID?
    private var file: Task<Void, Never>?
    private var fileKind: FileKind?
    private var saves = 0
    private var saveWaiters: [CheckedContinuation<Void, Never>] = []

    package init(document: WorldDocument) { self.document = document }

    package var diagnosticID: String? { (active?.id ?? actionID ?? fileID)?.uuidString }

    package var busy: Bool { active != nil || retired }
    package var preparing: Bool { active?.kind == .preparation }
    package var preparingFile: Bool { fileBusy && fileKind == .preparation }
    package var hasAcceptedWrites: Bool { fileBusy && fileKind == .write || saves > 0 }

    package func beginSave() { saves += 1 }

    package func finishSave() {
        saves -= 1
        guard saves == 0 else { return }
        let waiters = saveWaiters
        saveWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    package func waitForAcceptedWrites() async {
        if fileKind == .write { await file?.value }
        if saves > 0 { await withCheckedContinuation { saveWaiters.append($0) } }
    }

    package func start<Value: Sendable>(
        kind: Kind, command: String = "Edit", screen: String = "World", revision: UInt64? = nil,
        work: @escaping @Sendable (WorldDocument, UUID) async throws -> Value,
        completed: @escaping @MainActor (Result<Value, Error>) async -> Void
    ) {
        guard !busy else { return }
        let precedingWrite = kind == .change && fileKind == .write ? file : nil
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
            change?.finish(result)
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
        fileBusy = true
        fileID = diagnostics ? UUID() : nil
        fileKind = kind
        let activity = issues?.beginActivity(command: command, screen: screen, revision: revision)
        let issues = issues
        file = Task {
            defer {
                issues?.endActivity(activity)
                fileBusy = false
                file = nil
                fileID = nil
                fileKind = nil
            }
            do {
                if let preceding {
                    do { try await preceding.wait() } catch {
                        throw WorldError.invalid("Save was not started because the edit did not complete. Review the edit and choose Save again.")
                    }
                }
                try Task.checkCancellation()
                try await work()
                if kind == .preparation { try Task.checkCancellation() }
                if !retired { completed(nil) }
            } catch { if !retired { completed(error) } }
        }
    }

    package func cancelPreparation() {
        if preparing { action?.cancel() }
        if preparingFile { file?.cancel() }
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
        await file?.value
        await waitForAction()
    }

    package func settle() async {
        if let active { _ = await cancel(active.id) }
        await waitForAction()
        await file?.value
    }

    package func settleAcceptedChanges() async {
        if active?.kind == .history { await action?.value }
        if let active { _ = await cancel(active.id) }
        await document.waitForOperation()
        await waitForAcceptedWrites()
    }

    package func retire() {
        retired = true
        action?.cancel()
        if preparingFile { file?.cancel() }
    }
}
