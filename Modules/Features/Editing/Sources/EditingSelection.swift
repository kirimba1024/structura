import Analysis
import Concurrency
import DataEditing
import Diagnostics
import Document
import Formats
import Foundation
import Meshing
import Voxel
import WorldModel

package struct EditingSelectionState: Equatable {
    package var a: BlockPosition?
    package var b: BlockPosition?
    private var target: SelectionEntity?
    package var cells: Set<BlockPosition>?
    package var group: EntitySelection?
    package var entity: WorldEntity? {
        get { target?.value }
        set { target = newValue.map(SelectionEntity.init) }
    }

    package init(a: BlockPosition? = nil, b: BlockPosition? = nil, entity: WorldEntity? = nil, cells: Set<BlockPosition>? = nil, group: EntitySelection? = nil)
    {
        self.a = a
        self.b = b
        self.cells = cells
        self.group = group
        target = entity.map(SelectionEntity.init)
    }
}

extension EditingSession {
    package func deleteSelection() {
        if virtualStructure != nil {
            clear()
            return
        }
        if let group = selectedGroup {
            guard !busy, preview == nil else { return }
            cancelGroupMovement()
            submit(.entityGroup(EntityGroupEdit(before: group, after: nil)), immediately: brushModel.applyImmediately)
            return
        }
        guard !busy, preview == nil, let request = selectionRequest else { return }
        placement.freezePlacement()
        let entity = request.entity
        let patch = entity.map { EntityPatch(before: [$0.data], after: [], scoped: false, selected: true) }
        if let entity, let patch {
            let edit = RegionEdit(selection: request.dependencyBounds, patchingEntities: patch, in: entity.containerColumn)
            submit(.edit(edit, label: "Delete entity"), immediately: brushModel.applyImmediately)
            return
        }
        let erase = BlockPattern(.init(state: .air, retainsWater: true))
        let edit = RegionEdit(
            selection: request.selection, state: BlockState.air, shape: selectionModel.shape, pattern: erase, cells: selectedCells,
            removeEntities: true, thickness: selectionModel.thickness)
        submit(.edit(edit, label: "Delete selection"), immediately: brushModel.applyImmediately)
    }

    package func selectCreature(at point: BlockPosition, onSelect: (@MainActor (WorldEntity) -> Void)? = nil) {
        guard !busy, preview == nil, !brushModel.strokeActive else { return }
        let document = document
        selectionModel.picking.start { [self] ticket in
            do {
                let column = try await document.column(point.column)
                guard selectionModel.picking.accepts(ticket), preview == nil, !brushModel.strokeActive else { return }
                guard let entity = column?.entities.first(where: { (try? EntityTree.block($0.data)) == point }) else {
                    statusModel.message = "The entity is no longer here"
                    return
                }
                if select(entity) { onSelect?(entity) }
            } catch is CancellationError {
            } catch { if selectionModel.picking.accepts(ticket) { fail(error) } }
        }
    }

    package func selectCreature(_ expected: WorldEntity, onSelect: (@MainActor (WorldEntity) -> Void)? = nil) {
        guard !busy, preview == nil, !brushModel.strokeActive else { return }
        selectionModel.picking.start { [self] ticket in
            do {
                let column = try await document.column(try expected.containerColumn ?? EntityTree.block(expected.data).column)
                guard selectionModel.picking.accepts(ticket), preview == nil, !brushModel.strokeActive else { return }
                guard
                    let entity = column?.entities.first(where: { candidate in
                        EntityIdentity(expected.data).map { EntityIdentity(candidate.data) == $0 } == true
                    })
                else {
                    if column?.entities.contains(expected) == true {
                        if select(expected) { onSelect?(expected) }
                    } else {
                        statusModel.message = "The entity is no longer here"
                    }
                    return
                }
                if select(entity) { onSelect?(entity) }
            } catch { if selectionModel.picking.accepts(ticket), !(error is CancellationError) { fail(error) } }
        }
    }

    package func setCorner(_ point: BlockPosition, second: Bool) {
        if setSelection(a: second ? cornerA : point, b: second ? point : cornerB) {
            statusModel.message = "Selection stays in world coordinates while you fly"
        }
    }

    package func resizeSelection(a: BlockPosition, b: BlockPosition) {
        guard preview == nil, selectedEntity == nil, selectedCells == nil else { return }
        if setSelection(a: a, b: b) {
            if isolation != nil, isolationTracksSelection { isolation = BlockSelection(a, b) }
            statusModel.message = "Selection resized · Blocks are unchanged"
        }
    }

    package func pick(_ ray: BlockRay, extending: Bool, onSelection: (@MainActor () -> Void)? = nil) {
        guard !busy, brushModel.pointerTool == .select, preview == nil, !brushModel.strokeActive else { return }
        let document = document
        statusModel.message = "Reading the selected target…"
        selectionModel.picking.start { [self] ticket in
            do {
                let target = try await ray.target { try await document.buildingColumn($0) }
                guard selectionModel.picking.accepts(ticket), brushModel.pointerTool == .select, preview == nil, !brushModel.strokeActive else { return }
                switch target {
                case .block(let hit): choose(hit.position, extending: extending)
                case .entity(let entity):
                    if extending, selectionModel.pickingCorner == nil, selectedGroup != nil || selectedEntity != nil {
                        try await toggleEntitySelection(entity, current: { self.selectionModel.picking.accepts(ticket) })
                    } else if extending || selectionModel.pickingCorner != nil {
                        choose(try EntityTree.block(entity.data), extending: extending)
                    } else {
                        let shape = try await ray.entityShape?(entity)
                        guard selectionModel.picking.accepts(ticket), brushModel.pointerTool == .select, preview == nil, !brushModel.strokeActive else {
                            return
                        }
                        select(entity, shape: shape)
                    }
                case nil:
                    if structure != nil, !extending, selectionModel.pickingCorner == nil {
                        clear()
                    } else {
                        statusModel.message = "No target within 512 blocks; move closer"
                    }
                    return
                }
                onSelection?()
            } catch is CancellationError {
            } catch { if selectionModel.picking.accepts(ticket) { fail(error) } }
        }
    }

    package func selectMapPoint(_ point: BlockPosition, exact: Bool, extending: Bool) {
        guard !busy else { return }
        guard !exact else {
            choose(point, extending: extending)
            return
        }
        let document = document
        selectionModel.picking.start { [self] ticket in
            do {
                let column = try await document.column(point.column)
                guard selectionModel.picking.accepts(ticket) else { return }
                guard let top = column?.surface(x: point.x, z: point.z) else {
                    statusModel.fileMessage = "This map point has no loaded blocks to select"
                    return
                }
                choose(BlockPosition(x: point.x, y: top, z: point.z), extending: extending)
            } catch is CancellationError {
            } catch { if selectionModel.picking.accepts(ticket) { fail(error) } }
        }
    }

    package func waitForSelection(includingEntityShape: Bool = true) async {
        await selectionModel.picking.wait()
        if includingEntityShape || selectedEntity == nil { await selectionModel.information.wait() }
    }

    package func isSelected(_ entity: WorldEntity) -> Bool {
        guard let selectedEntity else { return false }
        return EntityIdentity(entity.data).map { EntityIdentity(selectedEntity.data) == $0 } ?? (selectedEntity == entity)
    }

    @discardableResult package func select(_ entity: WorldEntity, shape: EntityShape? = nil) -> Bool {
        guard let point = try? EntityTree.block(entity.data) else { return false }
        let region = selectionModel.region ?? (selectedEntity == nil && (selection?.volume ?? 0) > 1 ? selectionModel.snapshot : nil)
        let preservesRegion = region?.selected.a.map { BlockSelection($0, region?.selected.b ?? $0).contains(point) } == true
        guard setSelection(a: point, b: point, entity: entity, preservingRegion: preservesRegion) else { return false }
        if let shape { selectionModel.showInformation(shape, for: entity) }
        if preservesRegion { selectionModel.region = region }
        selectionModel.pickingCorner = nil
        statusModel.message = "Selected \(ObjectNames.label(entity))"
        return true
    }

    @discardableResult package func focusRegion() -> Bool {
        guard !busy, preview == nil, let region = selectionModel.region else { return false }
        selectionModel.picking.cancel()
        blockTransform.cancel()
        placement.freezeStamping()
        placement.freezePlacement()
        selectionModel.region = nil
        selectionModel.restore(region)
        resetBlockInspection()
        statusModel.message = "Selection restored"
        return true
    }

    package func select(_ bounds: BlockSelection) {
        if setSelection(a: bounds.lower, b: bounds.upper) {
            statusModel.message = "Selection stays in world coordinates while you fly"
        }
    }

    package func choose(_ point: BlockPosition, extending: Bool) {
        guard !busy else { return }
        if let second = selectionModel.pickingCorner {
            selectionModel.pickingCorner = nil
            setCorner(point, second: second)
        } else if extending, cornerA != nil {
            setCorner(point, second: true)
        } else if setSelection(a: point, b: point) {
            statusModel.message = "Selection stays in world coordinates while you fly"
        }
    }

    private func setSelection(a: BlockPosition?, b: BlockPosition?, entity: WorldEntity? = nil, preservingRegion: Bool = false) -> Bool {
        guard !busy else { return false }
        func constrained(_ point: BlockPosition?) -> BlockPosition? {
            guard let point, entity == nil else { return point }
            return point.replacing(.y, with: max(height.minimum, min(height.maximum - 1, point.y)))
        }
        let a = constrained(a)
        let b = constrained(b)
        do {
            for point in [a, b].compactMap({ $0 }) { try BlockSelection(point, point).validateRange() }
        } catch {
            statusModel.message = "Selection coordinates exceed the supported world range"
            return false
        }
        selectionModel.picking.cancel()
        blockTransform.cancel()
        placement.freezeStamping()
        placement.freezePlacement()
        if preview != nil || presentedPreview != nil || previewWork.running { replacePreview(nil, accepting: nil) }
        resetBlockInspection()
        if !preservingRegion { selectionModel.region = nil }
        assignSelection(a: a, b: b, entity: entity)
        return true
    }

    package func clear() {
        guard !busy else { return }
        selectionModel.picking.cancel()
        blockTransform.cancel()
        placement.freezeStamping()
        placement.freezePlacement()
        if selectionRequest == nil { projections.update(nil) }
        virtualStructure = nil
        selectionModel.region = nil
        assignSelection(a: nil, b: nil)
        replacePreview(nil, accepting: nil)
        selectionModel.pickingCorner = nil
        resetBlockInspection()
        statusModel.message = "Selection cleared"
    }
}
