import Foundation
import Combine

@MainActor final class EditingOperations: ObservableObject {
    enum Kind { case preparation,change }
    struct Active {
        let id: UUID
        let kind: Kind
    }

    @Published private(set) var active: Active?
    @Published private(set) var fileBusy = false
    @Published private(set) var retired = false
    private let document: WorldDocument
    private var action: Task<Void,Never>?
    private var file: Task<Void,Never>?

    init(document: WorldDocument) { self.document = document }

    var busy: Bool { active != nil || retired }
    var preparing: Bool { active?.kind == .preparation }
    var accepting: Bool { active?.kind == .change }

    func start<Value: Sendable>(kind: Kind,work: @escaping @Sendable (WorldDocument,UUID) async throws -> Value,
                               completed: @escaping @MainActor (Result<Value,Error>) async -> Void) {
        guard !busy else { return }
        let id = UUID()
        active = Active(id: id,kind: kind)
        action = Task {
            defer { if active?.id == id { active = nil; action = nil } }
            let result: Result<Value,Error>
            do {
                try Task.checkCancellation()
                let value = try await work(document,id)
                if kind == .preparation { try Task.checkCancellation() }
                result = .success(value)
            } catch { result = .failure(error) }
            guard !retired,active?.id == id else { return }
            await completed(result)
        }
    }

    func startFile(work: @escaping @MainActor () async throws -> Void,completed: @escaping @MainActor (Error?) -> Void) {
        guard !busy,!fileBusy else { return }
        fileBusy = true
        file = Task {
            defer { fileBusy = false; file = nil }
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

    func waitForAction() async { await action?.value }

    func settle() async {
        if let active { _ = await cancel(active.id) }
        await action?.value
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
