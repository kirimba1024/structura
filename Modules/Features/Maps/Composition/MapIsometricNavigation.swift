import Voxel
import Meshing
import MapsCore
import Concurrency
import WorldModel

@MainActor final class MapIsometricNavigation {
    private let work = LatestTask()

    func click(_ ray: BlockRay,in session: DocumentSession,count: Int) {
        guard count > 1,session.canNavigateWorkspace,session.maps.shown,session.maps.mode == .isometric,
              let editing = session.editing,!editing.busy,editing.preview == nil,!editing.brushModel.strokeActive,
              let bounds = session.maps.contents[.top]?.frame.geometry?.bounds,
              let distance = ray.distance(to: bounds.lower.vector,bounds.upper.vector+1) else { return }
        let document = editing.document,maps = session.maps,navigation = session.workspaceRevision
        var clipped = BlockRay(origin: ray.origin+ray.direction*(distance+0.001),direction: ray.direction,bounds: bounds)
        clipped.includesFluids = true
        clipped.maximumDistance = 4096
        clipped.stopsAtUnavailable = true
        let pickingRay = clipped
        work.start { [weak session] ticket in
            let view = await document.snapshot()
            let point = try? await pickingRay.pick { address in
                guard address.x >= bounds.lower.column.x,address.x <= bounds.upper.column.x,
                      address.z >= bounds.lower.column.z,address.z <= bounds.upper.column.z else { return nil }
                return await maps.cachedColumn(address).map { view.column($0) } ?? view.created[address].map { view.column($0) }
            }
            let revision = await document.revision
            guard let point,let session,self.work.accepts(ticket),session.editing === editing,session.canNavigateWorkspace,
                  session.workspaceRevision == navigation,session.maps.shown,session.maps.mode == .isometric,
                  revision == view.revision,!editing.busy,editing.preview == nil,!editing.brushModel.strokeActive else { return }
            session.mapClick(point,teleport: true,exact: true,projection: .top)
        }
    }

    func cancel() { work.cancel() }
    func waitUntilIdle() async { await work.wait() }
}
