import Concurrency
import Document
import Formats
import Foundation
import WorldModel

@MainActor package struct NBTInputPreparation {
    package let source: String
    package let text: String
    package let root: NBT
    private let rootChanged: Bool
    private let tree: NBTTreeInput
    private let properties: NBTPropertiesInputSession
    private let inventory: InventoryInputSession
    private let field: NBTTreeInput.Field?
    private let propertySnapshot: NBTPropertiesInputSession.Snapshot
    private let inventorySnapshot: [InventoryInputSession.Target: InventorySlotSession.Snapshot]
    private let preparedInventory: [InventoryInputSession.Target: InventorySlotSession.HistoryState]

    package func matches(_ text: String) -> Bool {
        source.utf8.elementsEqual(text.utf8) && tree.field == field && properties.snapshot == propertySnapshot
            && inventory.snapshot == inventorySnapshot
    }

    package func accept(result: (text: String, root: NBT)? = nil, current: () -> String, update: (String) -> Void) throws {
        let text = result?.text ?? self.text
        let root = result?.root ?? self.root
        guard matches(current()) else { throw WorldError.invalid("The data or input changed. Review it and try again.") }
        update(text)
        guard current().utf8.elementsEqual(text.utf8) else { throw CancellationError() }
        if let field, tree.hasChanges { tree.accept(field, source: self.text) }
        tree.refresh(root, source: text)
        properties.discard()
        inventory.acceptPrepared(preparedInventory)
        if rootChanged || result != nil || !source.utf8.elementsEqual(text.utf8) {
            properties.roots.remember(root, text: text, replacing: source)
        }
    }

    package static func setField(
        current: @escaping @MainActor () -> String, update: @escaping @MainActor (String) -> Void,
        tree: NBTTreeInput, properties: NBTPropertiesInputSession, inventory: InventoryInputSession, worker: WorkPool, player: Bool = false
    ) async throws {
        guard let field = tree.field else { return }
        let prepared = try await prepare(current: current, tree: tree, properties: properties, inventory: inventory, worker: worker, player: player)
        try Task.checkCancellation()
        guard tree.field == field else { throw CancellationError() }
        try prepared.accept(current: current, update: update)
    }

    package static func prepare(
        current: @escaping @MainActor () -> String, tree: NBTTreeInput, properties: NBTPropertiesInputSession,
        inventory: InventoryInputSession, worker: WorkPool, player: Bool = false, typeBaseline: NBT? = nil
    ) async throws -> Self {
        await tree.waitForInput()
        await properties.waitForInput()
        try await inventory.waitForInput()
        try Task.checkCancellation()
        let source = current()
        let field = tree.field
        let editsField = tree.hasChanges
        let propertySnapshot = properties.snapshot
        let inventorySnapshot = inventory.snapshot
        let inventoryState = inventory.preparationState.filter { inventorySnapshot[$0.key] != nil }.sorted { $0.key.name < $1.key.name }
        if properties.hasChanges, propertySnapshot.baseline?.utf8.elementsEqual(source.utf8) != true {
            throw WorldError.invalid("The data changed while properties were being edited. Reset those fields to review the current values.")
        }
        if editsField, field?.source.utf8.elementsEqual(source.utf8) != true {
            throw WorldError.invalid("The NBT changed while this field was being edited. Your input is kept; cancel it to review the current value.")
        }
        let hasEdits = editsField || !propertySnapshot.edits.isEmpty || !inventoryState.isEmpty
        let empty = source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let initialRoot: NBT? = if empty && !player && !hasEdits { nil } else { try await tree.roots.read(source, worker: worker) }
        let (text, root, preparedInventory) = try await worker.runCancellable { check in
            var root = initialRoot ?? .compound([:])
            if editsField, let field {
                guard field.row.editable else { throw WorldError.invalid("This NBT field is no longer editable") }
                root = try NBTFieldSession.replacing(root, at: field.row.path, with: field.draft, player: player)
            }
            root = try propertySnapshot.applying(to: root, check: check)
            var slots: [InventoryInputSession.Target: InventorySlotSession.HistoryState] = [:]
            for (target, input) in inventoryState {
                try check()
                do {
                    let prepared = try InventorySlotSession.prepare(root, input: input, target: target, check: check)
                    root = prepared.root
                    slots[target] = prepared.state
                } catch is CancellationError { throw CancellationError() } catch {
                    throw WorldError.invalid(target.name + " · " + error.localizedDescription)
                }
            }
            if let typeBaseline { root = try root.preservingEmptyListTypes(from: typeBaseline, entityRoot: player) }
            try check()
            return (hasEdits ? try SNBT.encode(root) : source, root, slots)
        }
        try Task.checkCancellation()
        let prepared = Self(
            source: source, text: text, root: root, rootChanged: root != initialRoot, tree: tree, properties: properties, inventory: inventory,
            field: field, propertySnapshot: propertySnapshot, inventorySnapshot: inventorySnapshot,
            preparedInventory: preparedInventory)
        guard prepared.matches(current()) else { throw WorldError.invalid("New input arrived. Review it and try again; your values are kept.") }
        return prepared
    }
}
