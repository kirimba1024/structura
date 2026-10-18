import Voxel
import Meshing
import Rendering
import MapsCore
import Formats
import Document
import Concurrency
import WorldModel
import AppKit
import Observation

@Observable @MainActor final class MapIsometricPicking {
    private let work = LatestTask()
    private let hovering = LatestTask()
    private(set) var hoverBox: OutlineBox?
    private(set) var hoverLabel = ""

    func hover(_ ray: BlockRay,in session: DocumentSession) {
        guard session.canNavigateWorkspace,let editing = session.editing,let bounds = session.maps.contents[.top]?.frame.geometry?.bounds,
              let distance = ray.distance(to: bounds.lower.vector,bounds.upper.vector+1) else { clearHover(); return }
        let document = editing.document,maps = session.maps,shapes = session.entityShapes
        var clipped = BlockRay(origin: ray.origin+ray.direction*(distance+0.001),direction: ray.direction,includesFluids: ray.includesFluids,bounds: bounds)
        clipped.maximumDistance = 4096
        clipped.entityShape = { try await shapes?.shape($0) }
        clipped.additionalEntities = session.scenePlayer.entity.map { [$0] } ?? []
        let family = maps.creatureFamily,identifier = maps.creatureIdentifier
        clipped.entityVisible = { family.matches($0.id,value: identifier) }
        let pickingRay = clipped
        hovering.start { [weak session] ticket in
            let view = await document.snapshot()
            let target = try? await pickingRay.target { address in
                guard address.x >= bounds.lower.column.x,address.x <= bounds.upper.column.x,
                      address.z >= bounds.lower.column.z,address.z <= bounds.upper.column.z else { return nil }
                return await maps.cachedColumn(address).map { view.column($0) } ?? view.created[address].map { view.column($0) }
            }
            var box: OutlineBox?,label = ""
            switch target {
            case .block(let hit):
                let column = await maps.cachedColumn(hit.position.column).map { view.column($0) } ?? view.created[hit.position.column].map { view.column($0) }
                if let state = column?.sections[hit.position.section]?.state(hit.position.x & 15,hit.position.y & 15,hit.position.z & 15) {
                    box = OutlineBox(BlockSelection(hit.position,hit.position))
                    label = ObjectNames.display(state.name)+" · X \(hit.position.x)  Y \(hit.position.y)  Z \(hit.position.z)"
                }
            case .entity(let entity):
                if let shape = try? await shapes?.shape(entity) { box = OutlineBox(lower: shape.lower,upper: shape.upper) }
                else if let bounds = EntityBounds.box(entity) { box = OutlineBox(lower: bounds.lower,upper: bounds.upper) }
                label = ObjectNames.label(entity)
            case nil: break
            }
            guard let session,self.hovering.accepts(ticket),session.editing === editing,session.maps.shown,session.maps.mode == .isometric,
                  await document.revision == view.revision else { return }
            if self.hoverBox != box { self.hoverBox = box }
            if self.hoverLabel != label { self.hoverLabel = label }
        }
    }

    func clearHover() { hovering.cancel(); hoverBox = nil; hoverLabel = "" }

    func pick(_ ray: BlockRay,in session: DocumentSession,teleport: Bool,extending: Bool) {
        guard session.canNavigateWorkspace,let editing = session.editing,!editing.busy,editing.preview == nil,!editing.brushModel.strokeActive,
              let shapes = session.entityShapes,let bounds = session.maps.contents[.top]?.frame.geometry?.bounds,
              let distance = ray.distance(to: bounds.lower.vector,bounds.upper.vector+1) else { return }
        let document = editing.document,maps = session.maps
        var clipped = BlockRay(origin: ray.origin+ray.direction*(distance+0.001),direction: ray.direction,includesFluids: ray.includesFluids)
        clipped.bounds = bounds; clipped.maximumDistance = 4096
        clipped.entityShape = { try await shapes.shape($0) }
        clipped.additionalEntities = session.scenePlayer.entity.map { [$0] } ?? []
        let family = maps.creatureFamily,identifier = maps.creatureIdentifier
        clipped.entityVisible = { family.matches($0.id,value: identifier) }
        let pickingRay = clipped
        work.start { [weak session] ticket in
            let view = await document.snapshot()
            let target = try? await pickingRay.target { address in
                guard address.x >= bounds.lower.column.x,address.x <= bounds.upper.column.x,
                      address.z >= bounds.lower.column.z,address.z <= bounds.upper.column.z else { return nil }
                return await maps.cachedColumn(address).map { view.column($0) } ?? view.created[address].map { view.column($0) }
            }
            let point: BlockPosition
            switch target {
            case .block(let hit): point = hit.position
            case .entity(let entity):
                guard let position = try? EntityTree.block(entity.data) else { return }
                point = position
            case nil: return
            }
            let column = await maps.cachedColumn(point.column).map { view.column($0) } ?? view.created[point.column].map { view.column($0) }
            let revision = await document.revision
            guard let session,self.work.accepts(ticket),session.editing === editing,session.canNavigateWorkspace,
                  session.maps.shown,session.maps.mode == .isometric,revision == view.revision,
                  !editing.busy,editing.preview == nil,!editing.brushModel.strokeActive else { return }
            if teleport {
                if case .entity(let entity) = target { session.teleportMapEntity(MapEntity(name: "",position: point,entity: entity)) }
                else { session.mapClick(point,teleport: true,exact: true,projection: .top) }
                return
            }
            editing.brushModel.pointerTool = .select
            session.paintCatalogShown = false
            if case .entity(let entity) = target,!extending,editing.selectionModel.pickingCorner == nil {
                session.maps.marker = nil
                if MapMarkerLayout.same(entity,session.scenePlayer.entity) { session.scenePlayer.selectDisplayed(editing: editing) }
                else { session.scenePlayer.clear(); editing.select(entity) }
            } else {
                session.scenePlayer.clear()
                session.maps.marker = point
                editing.choose(point,extending: extending)
                if let column { editing.selectionModel.showInformation(column,at: point) }
            }
        }
    }

    func cancel() { work.cancel(); clearHover() }
    func waitUntilIdle() async { await work.wait(); await hovering.wait() }
}
