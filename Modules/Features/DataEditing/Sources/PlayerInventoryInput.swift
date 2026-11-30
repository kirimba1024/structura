import Formats
import Foundation
import WorldFiles
import WorldModel

extension PlayerSession {
    package func cancelFieldInput() {
        cancelUnacceptedText()
        for input in inventoryInputs.values { input.discard() }
        for input in propertyInputs.values { input.discard() }
        for input in treeInputs.values {
            input.discard()
            input.roots.clear()
        }
        inventoryInputs.removeAll()
        propertyInputs.removeAll()
        treeInputs.removeAll()
        inventoryInputChanged()
    }

    package func treeInput(for id: String?) -> NBTTreeInput {
        guard let id, id == chosen else { return NBTTreeInput() }
        if let input = treeInputs[id] { return input }
        let input = NBTTreeInput()
        input.changed = { [weak self] in self?.inventoryInputChanged() }
        treeInputs[id] = input
        return input
    }

    package func propertyInput(for id: String?) -> NBTPropertiesInputSession {
        guard let id, id == chosen else { return NBTPropertiesInputSession(worker: worker) }
        if let input = propertyInputs[id] { return input }
        let input = NBTPropertiesInputSession(worker: worker, roots: treeInput(for: id).roots)
        input.changed = { [weak self] in self?.inventoryInputChanged() }
        propertyInputs[id] = input
        return input
    }

    package func inventoryInput(for id: String?) -> InventoryInputSession {
        guard let id, id == chosen else { return InventoryInputSession() }
        if let input = inventoryInputs[id] { return input }
        let input = InventoryInputSession(roots: treeInput(for: id).roots)
        input.changed = { [weak self] in
            self?.inventoryInputChanged()
        }
        inventoryInputs[id] = input
        return input
    }

    package func prepareInput(for id: String) async throws -> NBTInputPreparation {
        guard let world, chosen == id, let player = documentData(for: id) else { throw CancellationError() }
        let scope = scopeID
        let inventory = inventoryInput(for: id)
        let properties = propertyInput(for: id)
        let tree = treeInput(for: id)
        let current: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            return self.world == world && scopeID == scope && chosen == id && !busy
                && inventoryInputs[id] === inventory && propertyInputs[id] === properties && treeInputs[id] === tree
        }
        do {
            let prepared = try await NBTInputPreparation.prepare(
                current: { current() ? self.documentText(for: id) ?? "" : "" },
                tree: tree, properties: properties, inventory: inventory, worker: worker, player: true, typeBaseline: player.player)
            guard current() else { throw CancellationError() }
            return prepared
        } catch {
            guard current() else { throw CancellationError() }
            throw error
        }
    }

    package func acceptInventoryInput(for id: String, acceptedForSave: Bool = false) async throws {
        guard chosen == id, hasUnacceptedInput(for: id) else { return }
        let prepared = try await prepareInput(for: id)
        guard let before = acceptedData(for: id), let player = documentData(for: id) else { throw CancellationError() }
        _ = try PlayerStorage.rootForEdit(player, prepared.root)
        try prepared.accept(
            current: { self.documentText(for: id) ?? "" },
            update: { value in
                _ = self.replaceData(id, expected: prepared.source, text: value, typeSource: prepared.root)
            })
        if before.player.player != prepared.root {
            await acceptedChange?(
                PlayerChange(
                    player: player.replacing(prepared.root), before: before.text, after: prepared.text, beforeValue: before.player.player,
                    acceptedForSave: acceptedForSave))
        }
    }
}
