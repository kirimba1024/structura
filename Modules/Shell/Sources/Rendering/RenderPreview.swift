import WorldModel
import Foundation
import Metal

struct RenderPreview: @unchecked Sendable {
    let geometry: (buffer: any MTLBuffer,count: Int)?
    let overlays: (buffer: any MTLBuffer,count: Int)?
    let origin: BlockPosition
    let entities: Set<Data>
    let mask: (buffer: any MTLBuffer,count: UInt32,origin: BlockPosition)
}
