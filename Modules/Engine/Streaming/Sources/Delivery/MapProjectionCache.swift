import Meshing
import MapsCore
import WorldModel
import Foundation
import Synchronization

package final class MapProjectionCache: Sendable {
    package init() {}
    package let rasters = MapRasterCache()
    private struct Entry {
        let geometry: MapGeometry
        let dependencies: DocumentDependencies
        let sourceRevision: UInt64
        let historyRevision: UInt64
        let frame: MapFrame

        var bytes: Int {
            frame.pixels.count+(frame.depths?.count ?? 0)*4+(frame.terrainHeights?.count ?? 0)*4+(frame.known?.count ?? 0)+frame.coverage.count*32+(frame.textures?.byteCount ?? 0)
        }
    }
    private let entries = Mutex<[Entry]>([])

    package func frame(_ geometry: MapGeometry,dependencies: DocumentDependencies,sourceRevision: UInt64,historyRevision: UInt64) -> MapFrame? {
        entries.withLock { values in
            guard let index = values.firstIndex(where: {
                $0.geometry == geometry && $0.dependencies == dependencies && $0.sourceRevision == sourceRevision && $0.historyRevision == historyRevision
            }) else { return nil }
            let entry = values.remove(at: index)
            values.append(entry)
            return entry.frame
        }
    }

    package func remember(_ frame: MapFrame,geometry: MapGeometry,dependencies: DocumentDependencies,sourceRevision: UInt64,historyRevision: UInt64) {
        entries.withLock { values in
            values.removeAll { $0.geometry == geometry }
            values.append(Entry(geometry: geometry,dependencies: dependencies,sourceRevision: sourceRevision,historyRevision: historyRevision,frame: frame))
            while values.count > 12 || values.reduce(0,{ $0+$1.bytes }) > 96 << 20 { values.removeFirst() }
        }
    }
}
