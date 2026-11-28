import Foundation
import WorldFiles

extension PlayerSession {
    package func treeInput(for id: String?) -> NBTTreeInput {
        guard let id else { return NBTTreeInput() }
        if let input = treeInputs[id] { return input }
        let input = NBTTreeInput()
        input.changed = { [weak self] in self?.inventoryInputChanged() }
        treeInputs[id] = input
        return input
    }

    package func propertyInput(for id: String?) -> NBTPropertiesInputSession {
        guard let id else { return NBTPropertiesInputSession(worker: worker) }
        if let input = propertyInputs[id] { return input }
        let input = NBTPropertiesInputSession(worker: worker, roots: treeInput(for: id).roots)
        input.changed = { [weak self] in self?.inventoryInputChanged() }
        propertyInputs[id] = input
        return input
    }

    package func inventoryInput(for id: String?) -> InventoryInputSession {
        guard let id else { return InventoryInputSession() }
        if let input = inventoryInputs[id] { return input }
        let input = InventoryInputSession(roots: treeInput(for: id).roots)
        input.changed = { [weak self] in
            self?.inventoryInputChanged()
        }
        inventoryInputs[id] = input
        return input
    }

    package func acceptInventoryInput(for id: String) async throws {
        guard let world, let player = draftSource(for: id) else { throw CancellationError() }
        guard hasPendingInput(for: id) else { return }
        let scope = scopeID
        let inventory = inventoryInput(for: id)
        let properties = propertyInput(for: id)
        let tree = treeInput(for: id)
        let isCurrent: @MainActor () -> Bool = {
            self.world == world && self.scopeID == scope && !self.busy
                && self.treeInputs[id] === tree && self.propertyInputs[id] === properties && self.inventoryInputs[id] === inventory
        }
        let prepared: NBTInputPreparation
        do {
            prepared = try await NBTInputPreparation.prepare(
                current: { isCurrent() ? self.draftText(for: id) ?? "" : "" },
                tree: tree, properties: properties, inventory: inventory, worker: worker, player: true, typeBaseline: player.player)
        } catch {
            guard isCurrent() else { throw CancellationError() }
            throw error
        }
        guard isCurrent() else { throw CancellationError() }
        _ = try PlayerStorage.rootKeepingVersion(player, prepared.root)
        try prepared.accept(
            current: { self.draftText(for: id) ?? "" },
            update: { _ = self.replaceDraft(id, expected: prepared.source, text: $0, typeSource: prepared.root) })
    }
}
