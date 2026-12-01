import Document
import Meshing
import WorldModel

package struct InspectionTarget: Sendable {
    package let target: BlockRay.Target?
    package private(set) var shape: EntityShape? = nil
    package private(set) var column: ChunkColumn? = nil
    package let revision: UInt64
    package private(set) var blockPreview: BlockClipboard? = nil

    package static func read(_ ray: BlockRay, document: WorldDocument, entities: Bool, placing: Bool? = nil, planeY: Int? = nil) async throws -> Self {
        let view = await document.snapshot()
        let read: @Sendable (ColumnAddress) async throws -> ChunkColumn? = { try await document.buildingColumn($0, view: view) }
        if let placing {
            let documentBounds = await document.bounds
            if let result = try await ray.brushHitWithColumn(placing: placing, planeY: planeY, inside: ray.bounds ?? documentBounds, read: read) {
                let column: ChunkColumn?
                if let traced = result.column { column = traced } else { column = try await read(result.hit.position.column) }
                return try block(result.hit, column: column, revision: view.revision)
            }
        } else if entities {
            if let result = try await ray.targetDetails(read: read) {
                switch result.target {
                case .entity:
                    return Self(target: result.target, shape: result.shape, revision: view.revision)
                case .block(let hit):
                    return try block(hit, column: result.column, revision: view.revision)
                }
            }
        } else if let result = try await ray.hitWithColumn(read: read) {
            return try block(result.hit, column: result.column, revision: view.revision)
        }
        return Self(target: nil, revision: view.revision)
    }

    private static func block(_ hit: BlockRay.Hit, column: ChunkColumn?, revision: UInt64) throws -> Self {
        guard let column else { return Self(target: nil, revision: revision) }
        let point = hit.position
        let state = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
        let objects = try column.blockEntities.filter { $0.position == point }.map { try $0.translated(by: .zero - point, dataVersion: column.dataVersion) }
        let preview = BlockClipboard(dataVersion: column.dataVersion, size: .init(repeating: 1), palette: [state], indices: [0], objects: objects)
        return Self(target: .block(hit), column: column, revision: revision, blockPreview: preview)
    }
}
