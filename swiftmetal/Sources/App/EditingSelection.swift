import Foundation

struct EditingSelectionState: Equatable {
    var a: BlockPosition?
    var b: BlockPosition?
    private var target: SelectionEntity?
    var cells: Set<BlockPosition>?
    var entity: WorldEntity? {
        get { target?.value }
        set { target = newValue.map(SelectionEntity.init) }
    }

    init(a: BlockPosition? = nil,b: BlockPosition? = nil,entity: WorldEntity? = nil,cells: Set<BlockPosition>? = nil) {
        self.a = a; self.b = b; self.cells = cells
        target = entity.map(SelectionEntity.init)
    }
}

extension EditingSession {
    func deleteSelection() {
        if virtualStructure != nil { clear(); return }
        guard !busy,preview == nil,let request = selectionRequest else { return }
        freezePlacement()
        let entity = request.entity
        let patch = entity.map { EntityPatch(before: [$0.data],after: [],scoped: false,selected: true) }
        let edit = RegionEdit(selection: request.selection,state: BlockFill.air,shape: shape,cells: selectedCells,
            removeEntities: entity == nil,changesBlocks: entity == nil,thickness: thickness,entityPatch: patch)
        perform { document,id in try await document.edit([edit],label: entity == nil ? "Delete selection" : "Delete entity",id: id) }
    }

    func selectCreature(at point: BlockPosition) {
        guard !busy else { return }
        let document = document
        picking.start { [self] ticket in
            do {
                let column = try await document.column(point.column)
                guard picking.accepts(ticket) else { return }
                guard let entity = column?.entities.first(where: { (try? EntityTree.block($0.data)) == point }) else {
                    message = "The entity is no longer here"; return
                }
                select(entity)
            } catch is CancellationError {
            } catch { if picking.accepts(ticket) { fail(error) } }
        }
    }

    func setCorner(_ point: BlockPosition,second: Bool) {
        if setSelection(a: second ? cornerA : point,b: second ? point : cornerB) {
            message = "Selection stays in world coordinates while you fly"
        }
    }

    func pick(_ ray: BlockRay,extending: Bool) {
        guard !busy else { return }
        let document = document
        message = "Reading the selected target…"
        picking.start { [self] ticket in
            do {
                let target = try await ray.target { try await document.column($0) }
                guard picking.accepts(ticket) else { return }
                switch target {
                case .block(let hit): choose(hit.position,extending: extending)
                case .entity(let entity):
                    if extending || pickingCorner != nil {
                        choose(try EntityTree.block(entity.data),extending: extending)
                    } else { select(entity) }
                case nil: message = "No target within 512 blocks; move closer"
                }
            } catch is CancellationError {
            } catch { if picking.accepts(ticket) { fail(error) } }
        }
    }

    func selectMapPoint(_ point: BlockPosition,exact: Bool,extending: Bool) {
        guard !busy else { return }
        guard !exact else { choose(point,extending: extending); return }
        let document = document
        picking.start { [self] ticket in
            do {
                let column = try await document.column(point.column)
                guard picking.accepts(ticket) else { return }
                guard let top = column?.surface(x: point.x,z: point.z) else {
                    reportFile("This map point has no loaded blocks to select")
                    return
                }
                choose(BlockPosition(x: point.x,y: top,z: point.z),extending: extending)
            } catch is CancellationError {
            } catch { if picking.accepts(ticket) { fail(error) } }
        }
    }

    func waitForSelection() async { await picking.wait() }

    func select(_ entity: WorldEntity) {
        guard let point = try? EntityTree.block(entity.data),setSelection(a: point,b: point,entity: entity) else { return }
        pickingCorner = nil
        message = "Selected \(ObjectNames.label(entity)) · Tab opens the cursor"
    }

    func select(_ bounds: BlockSelection) {
        if setSelection(a: bounds.lower,b: bounds.upper) {
            message = "Selection stays in world coordinates while you fly"
        }
    }

    func choose(_ point: BlockPosition,extending: Bool) {
        guard !busy else { return }
        if let second = pickingCorner {
            pickingCorner = nil
            setCorner(point,second: second)
        } else if extending,cornerA != nil {
            setCorner(point,second: true)
        } else if setSelection(a: point,b: point) {
            message = "Selection stays in world coordinates while you fly"
        }
    }

    private func setSelection(a: BlockPosition?,b: BlockPosition?,entity: WorldEntity? = nil) -> Bool {
        guard !busy else { return false }
        do {
            for point in [a,b].compactMap({ $0 }) { try BlockSelection(point,point).validateRange() }
        } catch {
            message = "Selection coordinates exceed the supported world range"
            return false
        }
        picking.cancel(); stopStamping(); freezePlacement(); preview = nil; resetBlockInspection()
        assignSelection(a: a,b: b,entity: entity)
        return true
    }

    func clear() {
        guard !busy else { return }
        picking.cancel()
        stopStamping(); freezePlacement()
        if selectionRequest == nil { projections.update(nil) }
        virtualStructure = nil
        assignSelection(a: nil,b: nil)
        preview = nil; pickingCorner = nil; resetBlockInspection()
        message = "Click a block or entity · Shift-click to extend"
    }
}
