import Concurrency
import Document
import Formats
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class NBTPropertiesInputSession {
    package struct Edit: Equatable, Sendable {
        package let property: NBTProperty
        package var text: String
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.property == rhs.property && lhs.text.utf8.elementsEqual(rhs.text.utf8)
        }
    }
    package struct Snapshot: Equatable, Sendable {
        package let baseline: String?
        package let edits: [String: Edit]
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.baseline.map(NBTString.init) == rhs.baseline.map(NBTString.init) && lhs.edits == rhs.edits
        }

        func applying(to original: NBT, check: () throws -> Void) throws -> NBT {
            var root = original
            for (_, edit) in edits.sorted(by: { $0.key < $1.key }) {
                try check()
                root = try NBTProperties.replacing(root, property: edit.property, text: edit.text)
            }
            return root
        }
    }
    package private(set) var fields: [NBTProperty] = []
    package private(set) var message = ""
    package private(set) var busy = false
    package var changed: (@MainActor () -> Void)?
    private var edits: [String: Edit] = [:]
    private var source: String?
    private var baseline: String?
    private var generation: UInt64 = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let worker: WorkPool
    package let roots: NBTRootSession
    package init(worker: WorkPool = InventoryInputSession.worker, roots: NBTRootSession = NBTRootSession()) {
        self.worker = worker
        self.roots = roots
    }
    package var hasChanges: Bool { !edits.isEmpty }
    package func hasChanges(in path: [NBTPath.Component]?) -> Bool {
        guard let path else { return hasChanges }
        return edits.values.contains { $0.property.path.starts(with: path) }
    }
    package var snapshot: Snapshot { Snapshot(baseline: baseline, edits: edits) }
    package func waitForInput() async {
        while busy { await withCheckedContinuation { waiters.append($0) } }
    }
    package func restoreHistory(_ value: Snapshot?) {
        generation &+= 1
        busy = false
        edits = value?.edits ?? [:]
        baseline = value?.baseline
        if let baseline { source = baseline }
        message = ""
        changed?()
    }
    package func text(for property: NBTProperty) -> String { edits[property.id]?.text ?? property.text }

    package func edit(_ text: String, property: NBTProperty) {
        guard source != nil else { return }
        if text.utf8.elementsEqual(property.text.utf8) {
            edits[property.id] = nil
        } else {
            if edits.isEmpty { baseline = source }
            edits[property.id] = Edit(property: edits[property.id]?.property ?? property, text: text)
        }
        if edits.isEmpty { baseline = nil }
        message = ""
        changed?()
    }

    package func refresh(
        _ text: String, entities: Bool = false, player: Bool = false, dataVersion: Int, focusPath: [NBTPath.Component]? = nil, sharedEntities: Bool = false
    ) async {
        generation &+= 1
        let ticket = generation
        do {
            let root = try await roots.read(text, worker: worker)
            let fields = try await worker.runCancellable { check in
                try check()
                if sharedEntities { return try NBTProperties.sharedEntityFlags(root, dataVersion: dataVersion) }
                return NBTProperties.read(
                    root, entities: entities, player: player, dataVersion: dataVersion, focusPath: focusPath)
            }
            guard !Task.isCancelled, generation == ticket else { return }
            self.fields = fields
            source = text
            if !hasChanges { message = "" }
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, generation == ticket else { return }
            fields = []
            source = nil
            message = text.isEmpty ? "This object has no stored properties." : "Open Advanced to review the data error: " + error.localizedDescription
        }
    }

    package func acceptAll(current: @escaping @MainActor () -> String, accept: @escaping @MainActor (String) -> Void) async throws {
        while busy { await withCheckedContinuation { waiters.append($0) } }
        try Task.checkCancellation()
        guard hasChanges else { return }
        let captured = snapshot
        let text = current()
        guard captured.baseline?.utf8.elementsEqual(text.utf8) == true else {
            message = "The data changed while these fields were being edited. Reset fields to review the current values; your input is kept."
            throw WorldError.invalid(message)
        }
        busy = true
        defer {
            busy = false
            let waiting = waiters
            waiters = []
            for waiter in waiting { waiter.resume() }
        }
        do {
            let original = try await roots.read(text, worker: worker)
            let updated = try await worker.runCancellable { check in
                let root = try captured.applying(to: original, check: check)
                return (try SNBT.encode(root), root)
            }
            try Task.checkCancellation()
            guard snapshot == captured, current().utf8.elementsEqual(text.utf8) else {
                throw WorldError.invalid("New input arrived. Review it and try again; your values are kept.")
            }
            accept(updated.0)
            guard current().utf8.elementsEqual(updated.0.utf8) else {
                throw WorldError.invalid("The object changed before the update was accepted; your input is kept.")
            }
            edits = [:]
            baseline = nil
            source = updated.0
            roots.remember(updated.1, text: updated.0, replacing: text)
            message = "Fields updated"
            changed?()
        } catch {
            message = error.localizedDescription
            throw error
        }
    }

    package func discard() {
        edits = [:]
        baseline = nil
        message = ""
        changed?()
    }

    package func discard(in path: [NBTPath.Component]?) {
        guard let path else {
            discard()
            return
        }
        edits = edits.filter { !$0.value.property.path.starts(with: path) }
        if edits.isEmpty { baseline = nil }
        message = ""
        changed?()
    }
}
