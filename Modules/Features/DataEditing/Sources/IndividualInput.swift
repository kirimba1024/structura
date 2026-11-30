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
        fileprivate let fields: NBTInputPreparation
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

    package func matches(_ prepared: Prepared) -> Bool {
        matches(prepared.input) && prepared.fields.matches(value.text)
    }

    package func cancel() {
        inventory.cancel()
        tree.cancel()
    }

    package func prepare(
        worker: WorkPool, catalog: Result<BlockCatalog, Error>?, expected: Snapshot, current: @escaping @MainActor () -> Bool
    ) async throws -> Prepared? {
        guard current(), matches(expected) else { return nil }
        let fields = try await NBTInputPreparation.prepare(
            current: { current() ? self.value.text : "" }, tree: tree, properties: properties,
            inventory: inventory, worker: worker, typeBaseline: expected.value.baseline)
        guard current(), matches(expected), fields.matches(value.text) else { return nil }
        let template: IndividualTemplate = {
            var value = expected.value
            value.text = fields.text
            return value
        }()
        let root = fields.root
        let result = try await worker.run { () -> (value: IndividualTemplate, clipboard: BlockClipboard, count: IndividualCountInput, root: NBT?) in
            var count = expected.count
            if template.kind != .item {
                return (template, try template.clipboard(catalog: catalog), count, nil)
            }
            let updated = try count.preparing(template, root: root)
            if let amount = IndividualCountInput.amount(in: updated.root) { count.accept(amount) }
            return (updated.value, try updated.value.clipboard(root: updated.root, catalog: catalog), count, updated.root)
        }
        guard current(), matches(expected), fields.matches(value.text) else { return nil }
        return Prepared(input: expected, value: result.value, clipboard: result.clipboard, count: result.count, root: result.root, fields: fields)
    }

    @discardableResult package func accept(_ prepared: Prepared, previewing: Bool = false) throws -> Bool {
        guard matches(prepared) else { return false }
        let updatesQuantity = !prepared.value.text.utf8.elementsEqual(prepared.fields.text.utf8)
        let result = updatesQuantity ? prepared.root.map { (text: prepared.value.text, root: $0) } : nil
        try prepared.fields.accept(result: result, current: { self.value.text }, update: { self.value.text = $0 })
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
