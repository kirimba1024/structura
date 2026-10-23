import WorldModel
import Meshing
import Foundation
import Metal

package struct PreviewRotation: Sendable {
    package let center: SIMD3<Double>
    package let radians: Double
    package init(center: SIMD3<Double>,radians: Double) { self.center = center; self.radians = radians }
    package func point(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let d = point-center,c = cos(radians),s = sin(radians)
        return center+SIMD3(d.x*c+d.z*s,d.y,-d.x*s+d.z*c)
    }
}

package struct RenderPreview: @unchecked Sendable {
    package let geometry: (buffer: any MTLBuffer,count: Int)?
    package let overlays: (buffer: any MTLBuffer,count: Int)?
    package let origin: BlockPosition
    package let entities: Set<Data>
    package let maskedColumns: Set<ColumnAddress>
    package let mask: (buffer: any MTLBuffer,count: UInt32,origin: BlockPosition)
    package let effects: [EntityEffect]
    package init(geometry: (buffer: any MTLBuffer,count: Int)?, overlays: (buffer: any MTLBuffer,count: Int)?, origin: BlockPosition, entities: Set<Data>, maskedColumns: Set<ColumnAddress>, mask: (buffer: any MTLBuffer,count: UInt32,origin: BlockPosition),effects: [EntityEffect] = []) {
        self.geometry = geometry
        self.overlays = overlays
        self.origin = origin
        self.entities = entities
        self.maskedColumns = maskedColumns
        self.mask = mask
        self.effects = effects
    }
}
