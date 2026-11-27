import Concurrency
import Document
import Formats
import Foundation
import Observation
import Voxel
import WorldModel

@Observable @MainActor package final class IndividualInput {
    package struct Snapshot: Sendable {
        package let id: UUID
        package let value: IndividualTemplate
        package let count: IndividualCountInput
    }

    package struct Prepared: Sendable {
        package let input: Snapshot
        package let value: IndividualTemplate
        package let clipboard: BlockClipboard
        package let count: IndividualCountInput
        package let root: NBT?
    }

    package let id = UUID()
    package var value: IndividualTemplate
    package let source: String
    package var name: String
    package var identifier: String
    package var message = ""
    package var failure: String?
    package var count: IndividualCountInput
    package let inventory: InventoryInputSession
    package let properties: NBTPropertiesInputSession
    package let tree: NBTTreeInput
    private let initialText: String
    private let initialState: BlockState
    private var previewedText: String?
    private var previewedState: BlockState?
    package var snapshot: Snapshot { Snapshot(id: id, value: value, count: count) }
    package var hasPendingFields: Bool { inventory.hasChanges || properties.hasChanges || tree.hasChanges }
    package var isModified: Bool {
        !value.text.utf8.elementsEqual(initialText.utf8) || value.state != initialState || count.hasChanges || hasPendingFields
    }
    package var previewIsCurrent: Bool {
        previewedText?.utf8.elementsEqual(value.text.utf8) == true && previewedState == value.state && !count.hasChanges && !hasPendingFields
    }
    package var previewStatus: String {
        previewIsCurrent ? "Template · Preview up to date" : previewedText == nil ? "Template · No preview yet" : "Template · Preview needs updating"
    }
    package func matches(_ snapshot: IndividualTemplate) -> Bool {
        value.text.utf8.elementsEqual(snapshot.text.utf8) && value.state == snapshot.state && value.kind == snapshot.kind
            && value.dataVersion == snapshot.dataVersion && value.baseline == snapshot.baseline
    }
    package func matches(_ snapshot: Snapshot) -> Bool { snapshot.id == id && matches(snapshot.value) && count == snapshot.count }

    package func cancel() {
        inventory.cancel()
        tree.cancel()
    }

    package func prepare(
        worker: WorkPool, catalog: Result<BlockCatalog, Error>?, expected: inout Snapshot, current: @escaping @MainActor () -> Bool
    ) async throws -> Prepared? {
        guard current(), matches(expected) else { return nil }
        try await tree.acceptAll(worker: worker, current: { current() ? self.value.text : "" }, accept: { self.value.text = $0 })
        try await properties.acceptAll(current: { current() ? self.value.text : "" }, accept: { self.value.text = $0 })
        try await inventory.acceptAll(current: { current() ? self.value.text : "" }, accept: { self.value.text = $0 })
        guard current(), value.state == expected.value.state, value.kind == expected.value.kind,
            value.dataVersion == expected.value.dataVersion, value.baseline == expected.value.baseline, count == expected.count
        else { return nil }
        expected = snapshot
        let input = expected
        let value = input.value
        let count = input.count
        let prepared: Prepared
        if value.kind != .item {
            prepared = try await worker.run { Prepared(input: input, value: value, clipboard: try value.clipboard(catalog: catalog), count: count, root: nil) }
        } else {
            if count.hasChanges, let problem = count.problem(dataVersion: value.dataVersion) {
                return try await worker.run { throw WorldError.invalid(problem) }
            }
            let root = try await properties.roots.read(value.text, worker: worker)
            prepared = try await worker.run {
                let updated = try count.preparing(value, root: root)
                var accepted = count
                if let amount = IndividualCountInput.amount(in: updated.root) { accepted.accept(amount) }
                return Prepared(
                    input: input, value: updated.value, clipboard: try updated.value.clipboard(root: updated.root, catalog: catalog), count: accepted,
                    root: updated.root)
            }
        }
        return current() && matches(input) ? prepared : nil
    }

    @discardableResult package func accept(_ prepared: Prepared, previewing: Bool = false) -> Bool {
        guard matches(prepared.input), !hasPendingFields else { return false }
        if let root = prepared.root, !prepared.value.text.utf8.elementsEqual(value.text.utf8) {
            properties.roots.remember(root, text: prepared.value.text, replacing: value.text)
        }
        value = prepared.value
        count = prepared.count
        if previewing { acceptPreview(value) }
        return true
    }
    package func clearPreview() {
        previewedText = nil
        previewedState = nil
    }
    package func acceptPreview(_ snapshot: IndividualTemplate) {
        previewedText = snapshot.text
        previewedState = snapshot.state
    }
    package init(value: IndividualTemplate, source: String, name: String, identifier: String) {
        self.value = value
        self.source = source
        self.name = name
        self.identifier = identifier
        initialText = value.text
        initialState = value.state
        let roots = NBTRootSession()
        inventory = InventoryInputSession(roots: roots)
        properties = NBTPropertiesInputSession(roots: roots)
        tree = NBTTreeInput(roots: roots)
        let stack = value.baseline?["Item"] ?? value.baseline?["item"]
        count = IndividualCountInput(ItemStackSchema.countTag(in: stack)?.integer ?? 1)
    }
}
