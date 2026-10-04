import Foundation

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
        pickEntity(at: point)
    }

    func setCorner(_ point: BlockPosition,second: Bool) {
        guard !busy else { return }
        guard (-30_000_000...30_000_000).contains(point.x),(-30_000_000...30_000_000).contains(point.z),(-2048..<2048).contains(point.y) else {
            message = "Selection coordinates exceed the supported world range"; return
        }
        picking?.cancel(); pickRevision += 1; preview = nil; selectedCells = nil; resetBlockInspection()
        assignSelection(a: second ? cornerA : point,b: second ? point : cornerB)
        message = "Selection stays in world coordinates while you fly"
    }

    func pick(_ ray: BlockRay,extending: Bool) {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        let ticket = pickRevision, document = document
        message = "Reading the selected target…"
        picking = Task {
            do {
                let target = try await ray.target { try await document.column($0) }
                guard ticket == pickRevision, !Task.isCancelled else { return }
                switch target {
                case .block(let hit): choose(hit.position,extending: extending)
                case .entity(let entity):
                    if extending || pickingCorner != nil {
                        choose(try EntityTree.block(entity.data),extending: extending)
                    } else { select(entity) }
                case nil: message = "No target within 512 blocks; move closer"
                }
            } catch is CancellationError {
            } catch { if ticket == pickRevision { fail(error) } }
        }
    }

    func selectMapPoint(_ point: BlockPosition,exact: Bool,extending: Bool) {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        guard !exact else { choose(point,extending: extending); return }
        let ticket = pickRevision,document = document
        picking = Task {
            do {
                let column = try await document.column(point.column)
                guard ticket == pickRevision,!Task.isCancelled else { return }
                guard let top = column?.surface(x: point.x,z: point.z) else {
                    reportFile("This map point has no loaded blocks to select")
                    return
                }
                choose(BlockPosition(x: point.x,y: top,z: point.z),extending: extending)
            } catch is CancellationError {
            } catch { if ticket == pickRevision { fail(error) } }
        }
    }

    func waitForSelection() async { await picking?.value }

    func select(_ entity: WorldEntity) {
        guard !busy,let point = try? EntityTree.block(entity.data) else { return }
        pickingCorner = nil
        choose(point,extending: false)
        assignSelection(a: cornerA,b: cornerB,entity: entity)
        message = "Selected \(ObjectNames.label(entity)) · Tab opens the cursor"
    }

    private func pickEntity(at point: BlockPosition) {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        let ticket = pickRevision,document = document
        picking = Task {
            do {
                let column = try await document.column(point.column)
                guard ticket == pickRevision,!Task.isCancelled else { return }
                guard let entity = column?.entities.first(where: { (try? EntityTree.block($0.data)) == point }) else {
                    message = "The entity is no longer here"; return
                }
                select(entity)
            } catch is CancellationError {
            } catch { if ticket == pickRevision { fail(error) } }
        }
    }

    func choose(_ point: BlockPosition,extending: Bool) {
        selectionFocusTicket += 1
        if let second = pickingCorner {
            pickingCorner = nil
            setCorner(point,second: second)
        } else if extending,cornerA != nil {
            setCorner(point,second: true)
        } else {
            assignSelection(a: nil,b: nil)
            setCorner(point,second: false)
            assignSelection(a: point,b: point)
        }
    }

    func clear() {
        guard !busy else { return }
        picking?.cancel(); pickRevision += 1
        stopStamping(); freezePlacement()
        virtualStructure = nil
        projections.update(nil)
        assignSelection(a: nil,b: nil)
        preview = nil; selectedCells = nil; pickingCorner = nil; resetBlockInspection()
        message = "Click a block or entity · Shift-click to extend"
    }

}
