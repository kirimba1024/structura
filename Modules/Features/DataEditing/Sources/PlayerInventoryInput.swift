import DataUI
import Foundation

extension PlayerSession {
    package func inventoryInput(for id: String?) -> InventoryInputSession {
        guard let id else { return InventoryInputSession() }
        if let input = inventoryInputs[id] { return input }
        let input = InventoryInputSession()
        input.changed = { [weak self] in
            self?.inventoryInputChanged()
        }
        inventoryInputs[id] = input
        return input
    }

    package func acceptInventoryInput(for id: String) async throws {
        guard let world,draftSource(for: id) != nil else { throw CancellationError() }
        let input = inventoryInput(for: id)
        try await input.acceptAll(current: { [weak self] in
            guard let self,self.world == world,inventoryInputs[id] === input else { return "" }
            return draftText(for: id) ?? ""
        },accept: { [weak self] value in
            guard let self,self.world == world,inventoryInputs[id] === input,let expected = draftText(for: id) else { return }
            _ = replaceDraft(id,expected: expected,text: value)
        })
        guard self.world == world,inventoryInputs[id] === input,draftSource(for: id) != nil else { throw CancellationError() }
    }
}
