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
        package let id: UUID
        package let target: Target
        package var revision: UInt64
        package var baseline: String
        package var text: String
        package let inventory: InventoryInputSession
        package let properties: NBTPropertiesInputSession
        package let tree: NBTTreeInput
        package var isDirty: Bool { !text.utf8.elementsEqual(baseline.utf8) || inventory.hasChanges || properties.hasChanges || tree.hasChanges }
        package func snapshot() -> Snapshot {
            Snapshot(
                id: id, target: target, revision: revision, baseline: baseline, text: text, inputSnapshot: inventory.snapshot,
                propertySnapshot: properties.snapshot, treeSnapshot: tree.hasChanges ? tree.field : nil)
        }
        package init(
            id: UUID = UUID(), target: Target, revision: UInt64, baseline: String, text: String
        ) {
            self.id = id
            self.target = target
            self.revision = revision
            self.baseline = baseline
            self.text = text
            let roots = NBTRootSession()
            inventory = InventoryInputSession(roots: roots)
            properties = NBTPropertiesInputSession(roots: roots)
            tree = NBTTreeInput(roots: roots)
        }
    }

    package struct Snapshot: Identifiable, Equatable, Sendable {
        package let id: UUID
        package let target: Target
        package let revision: UInt64
        package let baseline: String
        package let text: String
        package let inputSnapshot: [InventoryInputSession.Target: InventorySlotSession.Snapshot]
        package let propertySnapshot: NBTPropertiesInputSession.Snapshot
        package let treeSnapshot: NBTTreeInput.Field?
        package var hasCapturedChanges: Bool {
            !text.utf8.elementsEqual(baseline.utf8) || !inputSnapshot.isEmpty || !propertySnapshot.edits.isEmpty || treeSnapshot != nil
        }
        package var isDirty: Bool { hasCapturedChanges }
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.target == rhs.target && lhs.revision == rhs.revision
                && lhs.text.utf8.elementsEqual(rhs.text.utf8) && lhs.baseline.utf8.elementsEqual(rhs.baseline.utf8)
                && lhs.inputSnapshot == rhs.inputSnapshot && lhs.propertySnapshot == rhs.propertySnapshot && lhs.treeSnapshot == rhs.treeSnapshot
        }
    }

    private var drafts: [Draft] = []
    private var block: Target?
    private var entities: Target?
    package private(set) var revision: UInt64 = 0
    package var isDirty: Bool { drafts.contains(where: \.isDirty) }
    package var dirtyCount: Int { drafts.filter(\.isDirty).count }
    package var pending: [Snapshot] { drafts.filter(\.isDirty).map { $0.snapshot() } }
    package var inputBusy: Bool { drafts.contains { $0.inventory.inputBusy || $0.properties.busy || $0.tree.busy } }
    package struct HistoryState: Equatable {
        fileprivate struct Value {
            let snapshot: Snapshot
            let inventory: [InventoryInputSession.Target: InventorySlotSession.HistoryState]
        }
        fileprivate let values: [Value]
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.values.count == rhs.values.count
                && zip(lhs.values, rhs.values).allSatisfy {
                    let left = $0.snapshot
                    let right = $1.snapshot
                    return left.target == right.target && left.text.utf8.elementsEqual(right.text.utf8)
                        && left.baseline.utf8.elementsEqual(right.baseline.utf8) && $0.inventory == $1.inventory
                        && left.propertySnapshot == right.propertySnapshot && left.treeSnapshot == right.treeSnapshot
                }
        }
        package var estimatedBytes: Int {
            values.reduce(0) {
                $0 + ($1.snapshot.text.utf8.count + $1.snapshot.baseline.utf8.count) * 2 + $1.inventory.count * 2048
                    + ($1.snapshot.treeSnapshot.map { ($0.source.utf8.count + $0.draft.utf8.count) * 2 } ?? 0)
            }
        }
    }
    package var historyState: HistoryState {
        HistoryState(
            values: drafts.filter { $0.isDirty || $0.inventory.hasNavigation }.map {
                .init(snapshot: $0.snapshot(), inventory: $0.inventory.historyState)
            })
    }
    package func restoreHistory(_ state: HistoryState, revision: UInt64) {
        cancelInput()
        for index in drafts.indices where drafts[index].isDirty || drafts[index].inventory.hasNavigation {
            drafts[index].text = drafts[index].baseline
            drafts[index].inventory.discard()
            drafts[index].properties.discard()
            drafts[index].tree.discard()
        }
        for value in state.values {
            let snapshot = value.snapshot
            var draft =
                drafts.first { $0.id == snapshot.id }
                ?? Draft(
                    id: snapshot.id, target: snapshot.target, revision: revision, baseline: snapshot.baseline, text: snapshot.text)
            draft.revision = revision
            draft.baseline = snapshot.baseline
            draft.text = snapshot.text
            draft.inventory.restoreHistory(value.inventory)
            draft.properties.restoreHistory(snapshot.propertySnapshot)
            draft.tree.field = snapshot.treeSnapshot
            trackInput(draft)
            if let index = drafts.firstIndex(where: { $0.target == snapshot.target }) { drafts[index] = draft } else { drafts.append(draft) }
        }
        self.revision &+= 1
    }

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
        for draft in drafts where draft.target != target { draft.tree.roots.clear() }
        if let index = drafts.firstIndex(where: { $0.target == target }) {
            if reload || !drafts[index].isDirty && drafts[index].revision != revision {
                let replacement = Draft(target: target, revision: revision, baseline: text, text: text)
                replacement.inventory.restoreSelection(from: drafts[index].inventory)
                replacement.tree.restoreNavigation(from: drafts[index].tree)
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
        trackInput(value)
        return value
    }

    private func trackInput(_ value: Draft) {
        value.inventory.changed = { [weak self] in self?.revision &+= 1 }
        value.properties.changed = { [weak self] in self?.revision &+= 1 }
        value.tree.changed = { [weak self] in self?.revision &+= 1 }
    }

    package func current(_ target: Target) -> Draft? { drafts.first { $0.target == target } }
    package func capture(_ target: Target) -> Snapshot? { current(target)?.snapshot() }
    package func matches(_ snapshot: Snapshot) -> Bool { capture(snapshot.target) == snapshot }
    package func deactivate() {
        for draft in drafts { draft.tree.roots.clear() }
        block = nil
        entities = nil
        drafts.removeAll { !$0.isDirty }
    }
    package func cancelInput() {
        for draft in drafts {
            draft.inventory.cancel()
            draft.tree.cancel()
        }
    }
    package func discard() {
        cancelInput()
        revision &+= 1
        drafts = []
        deactivate()
    }

    @discardableResult package func discard(_ snapshot: Snapshot) -> Bool {
        guard matches(snapshot), let index = drafts.firstIndex(where: { $0.id == snapshot.id }) else { return false }
        drafts[index].inventory.discard()
        drafts[index].properties.discard()
        drafts[index].tree.discard()
        drafts[index].text = drafts[index].baseline
        revision &+= 1
        return true
    }

    package func accept(_ draft: Snapshot) {
        guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
        drafts[index].baseline = draft.text
        revision &+= 1
    }

    private func text(for target: Target?) -> String {
        guard let target else { return "" }
        return drafts.first { $0.target == target }?.text ?? ""
    }

    package func update(_ target: Target?, to text: String) {
        guard let target, let index = drafts.firstIndex(where: { $0.target == target }) else { return }
        drafts[index].text = text
        revision &+= 1
    }
}
