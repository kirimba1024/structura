import WorldModel
import Meshing
import Foundation
import Metal

package struct RenderPreview: @unchecked Sendable {
    package let geometry: (buffer: any MTLBuffer,count: Int)?
    package let overlays: (buffer: any MTLBuffer,count: Int)?
    package let origin: BlockPosition
    package let entities: Set<Data>
    package let mask: (buffer: any MTLBuffer,count: UInt32,origin: BlockPosition)
    package let effects: [EntityEffect]
    package init(geometry: (buffer: any MTLBuffer,count: Int)?, overlays: (buffer: any MTLBuffer,count: Int)?, origin: BlockPosition, entities: Set<Data>, mask: (buffer: any MTLBuffer,count: UInt32,origin: BlockPosition),effects: [EntityEffect] = []) {
        self.geometry = geometry
        self.overlays = overlays
        self.origin = origin
        self.entities = entities
        self.mask = mask
        self.effects = effects
    }
}
