import Document
import Foundation
import MapsCore
import Meshing
import WorldModel

package final class MapProjectionRequest: Sendable {
    package let geometry: MapGeometry
    package let view: DocumentView
    package let ticket: UInt64
    package let includeMarkers: Bool
    package let dependencies: DocumentDependencies

    package init(geometry: MapGeometry, view: DocumentView, ticket: UInt64, includeMarkers: Bool) {
        self.geometry = geometry
        self.view = view
        self.ticket = ticket
        self.includeMarkers = includeMarkers
        dependencies = view.dependencies(in: geometry.rasterDependencies)
    }
}

package final class MapProjectionPublication: Sendable {
    package let request: MapProjectionRequest
    package let columns: [ColumnAddress: ChunkColumn]
    package let loaded: Int
    package let total: Int
    package let complete: Bool
    package let fingerprints: [ColumnAddress: UInt32]?
    package let plan: MapRasterCache.Plan?

    package init(
        request: MapProjectionRequest, columns: [ColumnAddress: ChunkColumn], loaded: Int, total: Int, complete: Bool,
        fingerprints: [ColumnAddress: UInt32]? = nil, plan: MapRasterCache.Plan? = nil
    ) {
        self.request = request
        self.columns = columns
        self.loaded = loaded
        self.total = total
        self.complete = complete
        self.fingerprints = fingerprints
        self.plan = plan
    }
}
