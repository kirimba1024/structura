import Concurrency
import Foundation
import Maps
import MapsCore
import Meshing
import Voxel
import WorldModel

@MainActor final class MapIsometricNavigation {
    private let work = LatestTask()
    private let readColumn: @MainActor @Sendable (MapSession, ColumnAddress) async -> ChunkColumn?
    var presentedRegion: IsometricMapRegion?

    init(readColumn: @escaping @MainActor @Sendable (MapSession, ColumnAddress) async -> ChunkColumn? = { await $0.cachedColumn($1) }) {
        self.readColumn = readColumn
    }

    func ray(at point: CGPoint, size: CGSize) -> BlockRay? {
        guard let presentedRegion, MapInteraction.contains(point, size: size) else { return nil }
        return IsometricMetalView.camera(presentedRegion).ray(x: point.x / size.width * 2 - 1, y: 1 - point.y / size.height * 2)
    }

    func click(_ point: CGPoint, size: CGSize, in session: DocumentSession, count: Int) {
        guard count > 1 else { return }
        click(ray(at: point, size: size), in: session, count: count)
    }

    func click(_ ray: BlockRay?, in session: DocumentSession, count: Int) {
        guard count > 1 else { return }
        guard let ray, session.canMoveCameraFromMap, session.maps.shown, session.maps.mode == .isometric,
            let editing = session.editing,
            let bounds = session.maps.contents[.top]?.frame.geometry?.bounds,
            let distance = ray.distance(to: bounds.lower.vector, bounds.upper.vector + 1)
        else {
            cancel()
            return
        }
        let document = editing.document
        let maps = session.maps
        let input = MapPointerContext(session)
        let region = presentedRegion
        let readColumn = readColumn
        var clipped = BlockRay(origin: ray.origin + ray.direction * (distance + 0.001), direction: ray.direction, bounds: bounds)
        clipped.includesFluids = true
        clipped.maximumDistance = 4096
        clipped.stopsAtUnavailable = true
        let pickingRay = clipped
        work.start { [weak session] ticket in
            let view = await document.snapshot()
            let point = try? await pickingRay.pick { address in
                guard address.x >= bounds.lower.column.x, address.x <= bounds.upper.column.x,
                    address.z >= bounds.lower.column.z, address.z <= bounds.upper.column.z
                else { return nil }
                return await readColumn(maps, address).map { view.column($0) } ?? view.created[address].map { view.column($0) }
            }
            let revision = await document.revision
            guard let point, let session, self.work.accepts(ticket), session.editing === editing, session.canMoveCameraFromMap,
                MapPointerContext(session) == input, self.presentedRegion == region, revision == view.revision
            else { return }
            session.mapClick(point, teleport: true, exact: true, projection: .top)
        }
    }

    func cancel() { work.cancel() }
    func waitUntilIdle() async { await work.wait() }
}
