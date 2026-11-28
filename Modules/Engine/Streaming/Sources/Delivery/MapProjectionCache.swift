import Foundation
import MapsCore
import Meshing
import Synchronization
import WorldModel

package final class MapProjectionCache: Sendable {
    package init(byteLimit: Int = 96 << 20) { limit = max(0, byteLimit) }
    private let limit: Int
    package let rasters = MapRasterCache()
    private struct Entry {
        let geometry: MapGeometry
        let dependencies: DocumentDependencies
        let sourceRevision: UInt64
        let surfaceVersions: MapSurfaceVersions?
        let frame: MapFrame

        let bytes: Int
    }
    private let entries = Mutex<[Entry]>([])

    package func frame(
        _ geometry: MapGeometry, dependencies: DocumentDependencies, sourceRevision: UInt64, surfaceVersions: MapSurfaceVersions? = nil
    ) -> MapFrame? {
        entries.withLock { values in
            guard
                let index = values.firstIndex(where: {
                    $0.geometry == geometry && $0.dependencies == dependencies && $0.sourceRevision == sourceRevision
                        && $0.surfaceVersions == surfaceVersions
                })
            else { return nil }
            let entry = values.remove(at: index)
            values.append(entry)
            return entry.frame
        }
    }

    package func remember(
        _ frame: MapFrame, geometry: MapGeometry, dependencies: DocumentDependencies, sourceRevision: UInt64, surfaceVersions: MapSurfaceVersions? = nil
    ) {
        let entry = Entry(
            geometry: geometry, dependencies: dependencies, sourceRevision: sourceRevision, surfaceVersions: surfaceVersions, frame: frame,
            bytes: MemoryLayout<Entry>.stride + frame.estimatedBytes + dependencies.byteCount + (surfaceVersions?.byteCount ?? 0))
        entries.withLock { values in
            values.removeAll { $0.geometry == geometry }
            values.append(entry)
            while values.count > 12 || values.reduce(0, { $0 + $1.bytes }) > limit { values.removeFirst() }
        }
    }
}
