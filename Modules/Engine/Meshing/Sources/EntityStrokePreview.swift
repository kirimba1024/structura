import Foundation
import Voxel
import WorldModel

package struct EntityStrokePreview: Sendable {
    package static let limit = 8192
    package let id = UUID()
    package let origin: BlockPosition
    package private(set) var bounds: [SIMD4<Float>] = []
    package private(set) var totalCount = 0
    package var count: Int { bounds.count / 2 }
    package var byteCount: Int { bounds.count * MemoryLayout<SIMD4<Float>>.stride }

    package init(origin: BlockPosition) { self.origin = origin }

    package mutating func append(_ entity: WorldEntity, translatedBy offset: SIMD3<Double>) {
        totalCount += 1
        guard count < Self.limit else { return }
        let box = EntityBounds.box(entity) ?? (entity.position - SIMD3(repeating: 0.15), entity.position + SIMD3(repeating: 0.15))
        let translation = offset - origin.vector
        bounds.append(SIMD4(SIMD3<Float>(box.0 + translation), 0))
        bounds.append(SIMD4(SIMD3<Float>(box.1 + translation), 0))
    }
}
