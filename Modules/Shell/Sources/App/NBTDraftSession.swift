import DataUI
import Voxel
import Meshing
import MapsCore
import Document
import WorldModel
import Foundation
import Observation

@Observable @MainActor final class NBTDraftSession {
    enum Target: Equatable,Sendable {
        case block(BlockPosition)
        case entities(SelectionRequest)
    }

    @MainActor struct Draft: Identifiable,Sendable {
        let id = UUID()
        let target: Target
        let revision: UInt64
        var baseline: String
        var text: String
        let inventory = InventoryInputSession()
        var inputSnapshot: [InventoryInputSession.Target: InventorySlotSession.Input]? = nil
        var isDirty: Bool { text != baseline || inventory.hasChanges }
        func snapshot() -> Self { var value = self; value.inputSnapshot = inventory.snapshot; return value }
    }

    private var drafts: [Draft] = []
    private var block: Target?
    private var entities: Target?
    private(set) var revision: UInt64 = 0
    var isDirty: Bool { drafts.contains(where: \.isDirty) }
    var dirtyCount: Int { drafts.filter(\.isDirty).count }
    var pending: [Draft] { drafts.filter(\.isDirty).map { $0.snapshot() } }

    var blockText: String {
        get { text(for: block) }
        set { update(block,to: newValue) }
    }
    var entityText: String {
        get { text(for: entities) }
        set { update(entities,to: newValue) }
    }

    func install(_ target: Target,revision: UInt64,text: String,reload: Bool) -> Draft {
        self.revision &+= 1
        if let index = drafts.firstIndex(where: { $0.target == target }) {
            if reload || !drafts[index].isDirty && drafts[index].revision != revision {
                drafts[index] = Draft(target: target,revision: revision,baseline: text,text: text)
            }
        } else { drafts.append(Draft(target: target,revision: revision,baseline: text,text: text)) }
        switch target {
        case .block: block = target
        case .entities: entities = target
        }
        let value = drafts.first { $0.target == target }!
        value.inventory.changed = { [weak self] in self?.revision &+= 1 }
        return value.snapshot()
    }

    func current(_ target: Target) -> Draft? { drafts.first { $0.target == target }?.snapshot() }
    func deactivate() { block = nil; entities = nil; drafts.removeAll { !$0.isDirty } }
    func cancelInput() { for draft in drafts { draft.inventory.cancel() } }
    func discard() { cancelInput(); revision &+= 1; drafts = []; deactivate() }

    @discardableResult func discard(_ snapshot: Draft) -> Bool {
        guard let index = drafts.firstIndex(where: { $0.id == snapshot.id }),drafts[index].text == snapshot.text,drafts[index].baseline == snapshot.baseline,
              drafts[index].inventory.snapshot == snapshot.inputSnapshot else { return false }
        drafts[index].inventory.discard()
        drafts[index].text = drafts[index].baseline
        revision &+= 1
        return true
    }

    func accept(_ draft: Draft) {
        guard let index = drafts.firstIndex(where: { $0.target == draft.target }) else { return }
        drafts[index].baseline = draft.text
        revision &+= 1
    }

    private func text(for target: Target?) -> String {
        guard let target else { return "" }
        return drafts.first { $0.target == target }?.text ?? ""
    }

    private func update(_ target: Target?,to text: String) {
        guard let target,let index = drafts.firstIndex(where: { $0.target == target }) else { return }
        drafts[index].text = text
        revision &+= 1
    }
}
