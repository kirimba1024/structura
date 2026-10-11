import Voxel
import Meshing
import MapsCore
import Formats
import Concurrency
import WorldModel
import AppKit

@MainActor final class MapIsometricPicking {
    private let work = LatestTask()

    func pick(_ ray: BlockRay,in session: DocumentSession,teleport: Bool,extending: Bool) {
        guard session.canNavigateWorkspace,let editing = session.editing,!editing.busy,editing.preview == nil,!editing.brushModel.strokeActive,
              let shapes = session.entityShapes,let bounds = session.maps.contents[.top]?.frame.geometry?.bounds,
              let distance = ray.distance(to: bounds.lower.vector,bounds.upper.vector+1) else { return }
        let document = editing.document,maps = session.maps
        var clipped = BlockRay(origin: ray.origin+ray.direction*(distance+0.001),direction: ray.direction,includesFluids: ray.includesFluids)
        clipped.entityShape = { try await shapes.shape($0) }
        clipped.additionalEntities = session.scenePlayer.entity.map { [$0] } ?? []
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
            let revision = await document.status().revision
            guard let session,self.work.accepts(ticket),session.editing === editing,session.canNavigateWorkspace,
                  session.maps.shown,session.maps.mode == .isometric,revision == view.revision,
                  !editing.busy,editing.preview == nil,!editing.brushModel.strokeActive else { return }
            if teleport {
                if case .entity(let entity) = target { session.teleportMapEntity(MapEntity(name: "",position: point,entity: entity)) }
                else { session.mapClick(point,teleport: true,exact: true,projection: .top) }
                return
            }
            editing.brushModel.pointerTool = .select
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

    func cancel() { work.cancel() }
    func waitUntilIdle() async { await work.wait() }
}
