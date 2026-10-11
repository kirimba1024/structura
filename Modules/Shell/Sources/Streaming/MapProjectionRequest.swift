import WorldModel
import Foundation

final class MapProjectionRequest: Sendable {
    let geometry: MapGeometry
    let view: DocumentView
    let ticket: UInt64
    let includeMarkers: Bool
    let dependencies: DocumentDependencies

    init(geometry: MapGeometry,view: DocumentView,ticket: UInt64,includeMarkers: Bool) {
        self.geometry = geometry; self.view = view
        self.ticket = ticket; self.includeMarkers = includeMarkers
        dependencies = view.dependencies(in: geometry.bounds)
    }
}

final class MapProjectionPublication: Sendable {
    let request: MapProjectionRequest
    let columns: [ColumnAddress: ChunkColumn]
    let loaded: Int
    let total: Int
    let complete: Bool
    let fingerprints: [ColumnAddress: UInt32]?
    let plan: MapRasterCache.Plan?

    init(request: MapProjectionRequest,columns: [ColumnAddress: ChunkColumn],loaded: Int,total: Int,complete: Bool,
         fingerprints: [ColumnAddress: UInt32]? = nil,plan: MapRasterCache.Plan? = nil) {
        self.request = request; self.columns = columns
        self.loaded = loaded; self.total = total; self.complete = complete
        self.fingerprints = fingerprints; self.plan = plan
    }
}
