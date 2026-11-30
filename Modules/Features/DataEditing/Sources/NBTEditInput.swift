import Document
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class NBTEditInput {
    package init() {}
    package enum Target: Equatable, Sendable {
        case block(BlockPosition)
        case entities(SelectionRequest)
    }

    @MainActor package struct Value: Identifiable, Sendable {
        package let id: UUID
        package let target: Target
        package var revision: UInt64
        package var baseline: String
        package var text: String
        package var blockState: BlockState?
        package var baselineState: BlockState?
        package let inventory: InventoryInputSession
        package let properties: NBTPropertiesInputSession
        package let tree: NBTTreeInput
        package var isDirty: Bool {
            blockState != baselineState || !text.utf8.elementsEqual(baseline.utf8) || inventory.hasChanges || properties.hasChanges || tree.hasChanges
        }
        package func snapshot() -> Snapshot {
            Snapshot(
                id: id, target: target, revision: revision, baseline: baseline, text: text, inputSnapshot: inventory.snapshot,
                propertySnapshot: properties.snapshot, treeSnapshot: tree.hasChanges ? tree.field : nil, blockState: blockState, baselineState: baselineState)
        }
        package init(
            id: UUID = UUID(), target: Target, revision: UInt64, baseline: String, text: String, blockState: BlockState? = nil
        ) {
            self.id = id
            self.target = target
            self.revision = revision
            self.baseline = baseline
            self.text = text
            self.blockState = blockState
            baselineState = blockState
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
        package var blockState: BlockState? = nil
        package var baselineState: BlockState? = nil
        package var hasCapturedChanges: Bool {
            blockState != baselineState || !text.utf8.elementsEqual(baseline.utf8) || !inputSnapshot.isEmpty || !propertySnapshot.edits.isEmpty
                || treeSnapshot != nil
        }
        package var isDirty: Bool { hasCapturedChanges }
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.target == rhs.target && lhs.revision == rhs.revision
                && lhs.text.utf8.elementsEqual(rhs.text.utf8) && lhs.baseline.utf8.elementsEqual(rhs.baseline.utf8)
                && lhs.inputSnapshot == rhs.inputSnapshot && lhs.propertySnapshot == rhs.propertySnapshot && lhs.treeSnapshot == rhs.treeSnapshot
                && lhs.blockState == rhs.blockState && lhs.baselineState == rhs.baselineState
        }
    }

    private var active: Value?
    package private(set) var revision: UInt64 = 0
    package var isDirty: Bool { active?.isDirty == true }
    package var dirtyCount: Int { isDirty ? 1 : 0 }
    package var pending: [Snapshot] { active.flatMap { $0.isDirty ? [$0.snapshot()] : nil } ?? [] }
    package var inputBusy: Bool { active.map { $0.inventory.inputBusy || $0.properties.busy || $0.tree.busy } ?? false }

    package var blockText: String {
        get { if case .block = active?.target { active?.text ?? "" } else { "" } }
        set { if case .block = active?.target { update(active?.target, to: newValue) } }
    }
    package var entityText: String {
        get { if case .entities = active?.target { active?.text ?? "" } else { "" } }
        set { if case .entities = active?.target { update(active?.target, to: newValue) } }
    }

    package func install(_ target: Target, revision: UInt64, text: String, reload: Bool, blockState: BlockState? = nil) -> Value {
        self.revision &+= 1
        if let current = active, current.target == target, !reload, current.isDirty || current.revision == revision {
            return current
        }
        let previous = active?.target == target ? active : nil
        let value = Value(target: target, revision: revision, baseline: text, text: text, blockState: blockState)
        if let previous {
            value.inventory.restoreSelection(from: previous.inventory)
            value.tree.restoreNavigation(from: previous.tree)
        }
        deactivate()
        value.inventory.changed = { [weak self] in self?.revision &+= 1 }
        value.properties.changed = { [weak self] in self?.revision &+= 1 }
        value.tree.changed = { [weak self] in self?.revision &+= 1 }
        active = value
        return value
    }

    package func current(_ target: Target) -> Value? { active?.target == target ? active : nil }
    package func capture(_ target: Target) -> Snapshot? { current(target)?.snapshot() }
    package func matches(_ snapshot: Snapshot) -> Bool { capture(snapshot.target) == snapshot }
    package func deactivate() {
        active?.inventory.discard()
        active?.properties.discard()
        active?.tree.discard()
        active?.tree.roots.clear()
        active = nil
        revision &+= 1
    }
    package func cancelInput() {
        active?.inventory.cancel()
        active?.tree.cancel()
    }
    package func discard() { deactivate() }

    @discardableResult package func discard(_ snapshot: Snapshot) -> Bool {
        guard matches(snapshot), var value = active else { return false }
        value.inventory.discard()
        value.properties.discard()
        value.tree.discard()
        value.text = value.baseline
        value.blockState = value.baselineState
        active = value
        revision &+= 1
        return true
    }

    package func accept(_ snapshot: Snapshot) {
        guard active?.id == snapshot.id else { return }
        active?.baseline = snapshot.text
        active?.baselineState = snapshot.blockState
        revision &+= 1
    }

    package func update(_ target: Target?, to text: String) {
        guard let target, active?.target == target else { return }
        active?.text = text
        revision &+= 1
    }

    package func updateBlockState(at point: BlockPosition, to state: BlockState) {
        guard active?.target == .block(point), active?.blockState != state else { return }
        active?.blockState = state
        revision &+= 1
    }
}
