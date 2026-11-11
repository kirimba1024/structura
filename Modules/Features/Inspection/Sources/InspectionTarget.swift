import Document
import Foundation
import Meshing
import WorldModel

package final class InspectionTarget: Sendable {
    package let target: BlockRay.Target?
    package let shape: EntityShape?
    package let column: ChunkColumn?
    package let revision: UInt64
    package let blockPreview: BlockClipboard?

    private init(target: BlockRay.Target?, shape: EntityShape?, column: ChunkColumn?, revision: UInt64, blockPreview: BlockClipboard? = nil) {
        self.target = target
        self.shape = shape
        self.column = column
        self.revision = revision
        self.blockPreview = blockPreview
    }

    package static func read(_ ray: BlockRay, document: WorldDocument, entities: Bool, placing: Bool? = nil, planeY: Int? = nil) async throws
        -> InspectionTarget
    {
        let revision = await document.revision
        if let placing {
            let documentBounds = await document.bounds
            let bounds = ray.bounds ?? documentBounds
            let hit = try await ray.brushHit(placing: placing, planeY: planeY, inside: bounds) { try await document.buildingColumn($0) }
            return try await resolve(hit.map(BlockRay.Target.block), ray: ray, document: document, revision: revision, building: true)
        }
        let target =
            entities
            ? try await ray.target { try await document.column($0) }
            : try await ray.hit { try await document.column($0) }.map(BlockRay.Target.block)
        return try await resolve(target, ray: ray, document: document, revision: revision)
    }

    private static func resolve(_ target: BlockRay.Target?, ray: BlockRay, document: WorldDocument, revision: UInt64, building: Bool = false) async throws
        -> InspectionTarget
    {
        switch target {
        case .entity(let entity):
            let shape = try await ray.entityShape?(entity)
            return InspectionTarget(target: target, shape: shape, column: nil, revision: revision)
        case .block(let hit):
            let column = try await building ? document.buildingColumn(hit.position.column) : document.column(hit.position.column)
            let preview: BlockClipboard?
            if let column {
                let p = hit.position
                let state = column.sections[p.section]?.state(p.x & 15, p.y & 15, p.z & 15) ?? .air
                let objects = try column.blockEntities.filter { $0.position == p }.map { try $0.translated(by: .zero - p, dataVersion: column.dataVersion) }
                preview = BlockClipboard(dataVersion: column.dataVersion, size: .init(repeating: 1), palette: [state], indices: [0], objects: objects)
            } else {
                preview = nil
            }
            return InspectionTarget(target: target, shape: nil, column: column, revision: revision, blockPreview: preview)
        case nil: return InspectionTarget(target: nil, shape: nil, column: nil, revision: revision)
        }
    }
}
