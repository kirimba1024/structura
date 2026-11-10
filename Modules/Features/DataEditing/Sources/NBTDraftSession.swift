import Document
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class NBTDraftSession {
    package init() {}
    package enum Target: Equatable, Sendable {
        case block(BlockPosition)
        case entities(SelectionRequest)
    }

    @MainActor package struct Draft: Identifiable, Sendable {
        package let id = UUID()
        package let target: Target
        package let revision: UInt64
        package var baseline: String
        package var text: String
        package let inventory = InventoryInputSession()
        package let properties = NBTPropertiesInputSession()
        package var inputSnapshot: [InventoryInputSession.Target: InventorySlotSession.Snapshot]? = nil
        package var propertySnapshot: NBTPropertiesInputSession.Snapshot? = nil
        package var isDirty: Bool { text != baseline || inventory.hasChanges || properties.hasChanges }
        package var hasCapturedChanges: Bool {
            text != baseline || inputSnapshot?.isEmpty == false || propertySnapshot?.edits.isEmpty == false
        }
        package func snapshot() -> Self {
            var value = self
            value.inputSnapshot = inventory.snapshot
            value.propertySnapshot = properties.snapshot
            return value
        }
        package init(
            target: Target, revision: UInt64, baseline: String, text: String,
            inputSnapshot: [InventoryInputSession.Target: InventorySlotSession.Snapshot]? = nil
        ) {
            self.target = target
            self.revision = revision
            self.baseline = baseline
            self.text = text
            self.inputSnapshot = inputSnapshot
        }
    }

    private var drafts: [Draft] = []
    private var block: Target?
    private var entities: Target?
    package private(set) var revision: UInt64 = 0
    package var isDirty: Bool { drafts.contains(where: \.isDirty) }
    package var dirtyCount: Int { drafts.filter(\.isDirty).count }
    package var pending: [Draft] { drafts.filter(\.isDirty).map { $0.snapshot() } }

    package var blockText: String {
        get { text(for: block) }
        set { update(block, to: newValue) }
    }
    package var entityText: String {
        get { text(for: entities) }
        set { update(entities, to: newValue) }
    }

    package func install(_ target: Target, revision: UInt64, text: String, reload: Bool) -> Draft {
        self.revision &+= 1
        if let index = drafts.firstIndex(where: { $0.target == target }) {
            if reload || !drafts[index].isDirty && drafts[index].revision != revision {
                let replacement = Draft(target: target, revision: revision, baseline: text, text: text)
                replacement.inventory.restoreSelection(from: drafts[index].inventory)
                drafts[index] = replacement
            }
        } else {
            drafts.append(Draft(target: target, revision: revision, baseline: text, text: text))
        }
        switch target {
        case .block: block = target
        case .entities: entities = target
        }
        let value = drafts.first { $0.target == target }!
        value.inventory.changed = { [weak self] in self?.revision &+= 1 }
        value.properties.changed = { [weak self] in self?.revision &+= 1 }
        return value.snapshot()
    }

    package func current(_ target: Target) -> Draft? { drafts.first { $0.target == target }?.snapshot() }
    package func deactivate() {
        block = nil
        entities = nil
        drafts.removeAll { !$0.isDirty }
    }
    package func cancelInput() { for draft in drafts { draft.inventory.cancel() } }
    package func discard() {
        cancelInput()
        revision &+= 1
        drafts = []
        deactivate()
    }

    @discardableResult package func discard(_ snapshot: Draft) -> Bool {
        guard let index = drafts.firstIndex(where: { $0.id == snapshot.id }), drafts[index].text == snapshot.text, drafts[index].baseline == snapshot.baseline,
            drafts[index].inventory.snapshot == snapshot.inputSnapshot, drafts[index].properties.snapshot == snapshot.propertySnapshot
        else { return false }
        drafts[index].inventory.discard()
        drafts[index].properties.discard()
        drafts[index].text = drafts[index].baseline
        revision &+= 1
        return true
    }

    package func accept(_ draft: Draft) {
        guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
        drafts[index].baseline = draft.text
        revision &+= 1
    }

    private func text(for target: Target?) -> String {
        guard let target else { return "" }
        return drafts.first { $0.target == target }?.text ?? ""
    }

    private func update(_ target: Target?, to text: String) {
        guard let target, let index = drafts.firstIndex(where: { $0.target == target }) else { return }
        drafts[index].text = text
        revision &+= 1
    }
}
