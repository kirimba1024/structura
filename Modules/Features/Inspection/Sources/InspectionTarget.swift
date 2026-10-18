import Meshing
import Document
import WorldModel
import Foundation

package final class InspectionTarget: Sendable {
    package let target: BlockRay.Target?
    package let shape: EntityShape?
    package let column: ChunkColumn?
    package let revision: UInt64

    private init(target: BlockRay.Target?,shape: EntityShape?,column: ChunkColumn?,revision: UInt64) {
        self.target = target; self.shape = shape; self.column = column; self.revision = revision
    }

    package static func read(_ ray: BlockRay,document: WorldDocument,entities: Bool,placing: Bool? = nil,planeY: Int? = nil) async throws -> InspectionTarget {
        let revision = await document.revision
        if let placing {
            let documentBounds = await document.bounds
            let bounds = ray.bounds ?? documentBounds
            let point = try await ray.brushPoint(placing: placing,planeY: planeY,inside: bounds) { try await document.buildingColumn($0) }
            return try await resolve(point.map { .block(BlockRay.Hit(position: $0,normal: .zero)) },ray: ray,document: document,revision: revision)
        }
        let target = entities ? try await ray.target { try await document.column($0) }
            : try await ray.hit { try await document.column($0) }.map(BlockRay.Target.block)
        return try await resolve(target,ray: ray,document: document,revision: revision)
    }

    private static func resolve(_ target: BlockRay.Target?,ray: BlockRay,document: WorldDocument,revision: UInt64) async throws -> InspectionTarget {
        switch target {
        case .entity(let entity):
            let shape = try await ray.entityShape?(entity)
            return InspectionTarget(target: target,shape: shape,column: nil,revision: revision)
        case .block(let hit):
            let column = try await document.column(hit.position.column)
            return InspectionTarget(target: target,shape: nil,column: column,revision: revision)
        case nil: return InspectionTarget(target: nil,shape: nil,column: nil,revision: revision)
        }
    }
}
