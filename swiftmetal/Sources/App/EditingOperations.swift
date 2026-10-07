import Foundation
import Observation

@Observable @MainActor final class EditingOperations {
    enum Kind { case preparation,change }
    struct Active {
        let id: UUID
        let kind: Kind
    }

    private(set) var active: Active?
    private(set) var fileBusy = false
    private(set) var retired = false
    private let document: WorldDocument
    private var action: Task<Void,Never>?
    private var actionID: UUID?
    private var fileID: UUID?
    private var file: Task<Void,Never>?

    init(document: WorldDocument) { self.document = document }

    var diagnosticID: String? { (active?.id ?? fileID)?.uuidString }

    var busy: Bool { active != nil || retired }
    var preparing: Bool { active?.kind == .preparation }

    func start<Value: Sendable>(kind: Kind,work: @escaping @Sendable (WorldDocument,UUID) async throws -> Value,
                               completed: @escaping @MainActor (Result<Value,Error>) async -> Void) {
        guard !busy else { return }
        let id = UUID()
        active = Active(id: id,kind: kind)
        actionID = id
        action = Task {
            defer {
                if active?.id == id { active = nil }
                if actionID == id { action = nil; actionID = nil }
            }
            let result: Result<Value,Error>
            do {
                try Task.checkCancellation()
                let value = try await work(document,id)
                if kind == .preparation { try Task.checkCancellation() }
                result = .success(value)
            } catch { result = .failure(error) }
            guard !retired,active?.id == id else { return }
            if kind == .preparation { active = nil }
            await completed(result)
        }
    }

    func startFile(diagnostics: Bool = false,work: @escaping @MainActor () async throws -> Void,completed: @escaping @MainActor (Error?) -> Void) {
        guard !busy,!fileBusy else { return }
        fileBusy = true; fileID = diagnostics ? UUID() : nil
        file = Task {
            defer { fileBusy = false; file = nil; fileID = nil }
            do {
                try Task.checkCancellation()
                try await work()
                if !retired { completed(nil) }
            } catch { if !retired { completed(error) } }
        }
    }

    func cancelPreparation() { if preparing { action?.cancel() } }

    func cancel(_ id: UUID) async -> Bool {
        guard active?.id == id else { return false }
        action?.cancel()
        if preparing { return true }
        return await document.cancel(id)
    }

    func waitForAction() async {
        while let action { await action.value }
    }

    func settle() async {
        if let active { _ = await cancel(active.id) }
        await waitForAction()
        await file?.value
    }

    func settleAcceptedChanges(waitForSave: Bool) async {
        if let active { _ = await cancel(active.id) }
        await document.waitForOperation()
        if waitForSave { await file?.value }
    }

    func retire() {
        retired = true
        action?.cancel()
    }
}
