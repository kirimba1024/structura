import Foundation
import WorldModel

package struct PreparedPreview: Sendable {
    package final class Resource: Sendable {
        package init() {}
    }
    package struct Placement: Equatable, Sendable {
        package let size: SIMD3<Int>
        package let remeshColumns: Set<ColumnAddress>
        package let masksTerrain: Bool
    }
    package let resource: Resource
    package let origin: BlockPosition
    package let placement: Placement?
    package var identity: ObjectIdentifier { ObjectIdentifier(resource) }

    package init(origin: BlockPosition) {
        resource = Resource()
        self.origin = origin
        placement = nil
    }

    private init(resource: Resource, origin: BlockPosition, placement: Placement) {
        self.resource = resource
        self.origin = origin
        self.placement = placement
    }

    package func placed(at origin: BlockPosition, size: SIMD3<Int>, remeshColumns: Set<ColumnAddress>, masksTerrain: Bool = true) -> Self {
        Self(resource: resource, origin: origin, placement: Placement(size: size, remeshColumns: remeshColumns, masksTerrain: masksTerrain))
    }
}

package final class PreparedIsolation: Sendable {
    package let byteCount: Int
    package let hasAnimatedEntities: Bool

    package init(byteCount: Int, hasAnimatedEntities: Bool) {
        self.byteCount = byteCount
        self.hasAnimatedEntities = hasAnimatedEntities
    }
}

package struct PreviewRotation: Sendable {
    package let center: SIMD3<Double>
    package let radians: Double
    package init(center: SIMD3<Double>, radians: Double) {
        self.center = center
        self.radians = radians
    }
    package func point(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let d = point - center
        let c = cos(radians)
        let s = sin(radians)
        return center + SIMD3(d.x * c + d.z * s, d.y, -d.x * s + d.z * c)
    }
}
