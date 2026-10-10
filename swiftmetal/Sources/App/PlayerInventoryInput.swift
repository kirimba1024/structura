import Foundation

extension PlayerSession {
    func inventoryInput(for id: String?) -> InventoryInputSession {
        guard let id else { return InventoryInputSession() }
        if let input = inventoryInputs[id] { return input }
        let input = InventoryInputSession()
        input.changed = { [weak self] in
            self?.inventoryInputChanged()
        }
        inventoryInputs[id] = input
        return input
    }

    func acceptInventoryInput(for id: String) async throws {
        guard chosen == id,let source = selected else { throw CancellationError() }
        let input = inventoryInput(for: id)
        try await input.acceptAll(current: { [weak self] in
            guard let self,chosen == id,selected?.world == source.world else { return "" }
            return text
        },accept: { [weak self] value in
            guard let self,chosen == id,selected?.world == source.world else { return }
            text = value
        })
        guard chosen == id,selected?.world == source.world else { throw CancellationError() }
    }
}
