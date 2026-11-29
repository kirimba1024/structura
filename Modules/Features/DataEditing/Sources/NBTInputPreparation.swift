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
        let propertySnapshot = properties.snapshot
        let inventorySnapshot = inventory.snapshot
        let inventoryState = inventory.historyState.filter { inventorySnapshot[$0.key] != nil }
        if properties.hasChanges, propertySnapshot.baseline?.utf8.elementsEqual(source.utf8) != true {
            throw WorldError.invalid("The data changed while properties were being edited. Reset those fields to review the current values.")
        }
        let initialRoot: NBT?
        let roots: NBTRootSession
        if !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let loaded = try await tree.roots.read(source, worker: worker)
            initialRoot = loaded
            roots = NBTRootSession(root: loaded, text: source)
        } else {
            initialRoot = nil
            roots = NBTRootSession()
        }
        let preparedTree = NBTTreeInput(roots: roots)
        preparedTree.field = field
        let preparedProperties = NBTPropertiesInputSession(worker: worker, roots: roots)
        let preparedInventory = InventoryInputSession(roots: roots)
        preparedInventory.restoreHistory(inventoryState)
        var text = source
        try await preparedTree.acceptAll(worker: worker, player: player, current: { text }, accept: { text = $0 })
        preparedProperties.restoreHistory(.init(baseline: text, edits: propertySnapshot.edits))
        try await preparedProperties.acceptAll(current: { text }, accept: { text = $0 })
        try await preparedInventory.acceptAll(current: { text }, accept: { text = $0 })
        let parsed: NBT
        if !player, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parsed = .compound([:])
        } else {
            parsed = try await roots.read(text, worker: worker)
        }
        let (root, rootChanged) = try await worker.run {
            let root = try typeBaseline.map { try parsed.preservingEmptyListTypes(from: $0, entityRoot: player) } ?? parsed
            return (root, root != initialRoot)
        }
        try Task.checkCancellation()
        let prepared = Self(
            source: source, text: text, root: root, rootChanged: rootChanged, tree: tree, properties: properties, inventory: inventory,
            field: field, propertySnapshot: propertySnapshot, inventorySnapshot: inventorySnapshot,
            preparedInventory: preparedInventory.preparationState)
        guard prepared.matches(current()) else { throw WorldError.invalid("New input arrived. Review it and try again; your values are kept.") }
        return prepared
    }
}
