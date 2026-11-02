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
    var translucent: (buffer: any MTLBuffer,count: Int)?
    var blendOrder: BlendOrder?
    package let origin: BlockPosition
    package let entities: Set<Data>
    package let maskedColumns: Set<ColumnAddress>
    package let mask: (buffer: any MTLBuffer,count: UInt32,origin: BlockPosition)
    package let sourceMaskOrigin: BlockPosition?
    package let sourceMaskedColumns: Set<ColumnAddress>
    package let effects: [EntityEffect]
    package let invalidatedLight: Set<ColumnAddress>
    package var bounds: [BlockSelection] = []
    package var byteCount: Int { (geometry?.buffer.length ?? 0)+(overlays?.buffer.length ?? 0)+(translucent?.buffer.length ?? 0)+mask.buffer.length+(blendOrder?.byteCount ?? 0) }
    package init(geometry: (buffer: any MTLBuffer,count: Int)?, overlays: (buffer: any MTLBuffer,count: Int)?, origin: BlockPosition, entities: Set<Data>, maskedColumns: Set<ColumnAddress>, mask: (buffer: any MTLBuffer,count: UInt32,origin: BlockPosition),effects: [EntityEffect] = [],invalidatedLight: Set<ColumnAddress> = [],sourceMaskOrigin: BlockPosition? = nil,sourceMaskedColumns: Set<ColumnAddress> = []) {
        self.geometry = geometry
        self.overlays = overlays
        self.translucent = nil;self.blendOrder = nil
        self.origin = origin
        self.entities = entities
        self.maskedColumns = maskedColumns
        self.mask = mask
        self.sourceMaskOrigin = sourceMaskOrigin
        self.sourceMaskedColumns = sourceMaskedColumns
        self.effects = effects
        self.invalidatedLight = invalidatedLight
    }
}

package struct RenderPlacementBody: Sendable {
    private let preview: RenderPreview
    private let size: SIMD3<Int>
    package var byteCount: Int { preview.byteCount }

    package init(_ preview: RenderPreview,size: SIMD3<Int>) { self.preview = preview; self.size = size }

    package func placed(at origin: BlockPosition,invalidatedLight: Set<ColumnAddress> = []) -> RenderPreview {
        let delta = SIMD3(origin.x-preview.origin.x,origin.y-preview.origin.y,origin.z-preview.origin.z)
        let extent = BlockSelection(origin,origin+(size &- SIMD3(repeating: 1)))
        var result = RenderPreview(geometry: preview.geometry,overlays: preview.overlays,origin: origin,entities: preview.entities,
            maskedColumns: Set(extent.columns).union(preview.sourceMaskedColumns),mask: (preview.mask.buffer,preview.mask.count,preview.mask.origin+delta),
            effects: preview.effects.map { $0.translated(SIMD3<Double>(delta)) },invalidatedLight: invalidatedLight,
            sourceMaskOrigin: preview.sourceMaskOrigin,sourceMaskedColumns: preview.sourceMaskedColumns)
        result.translucent = preview.translucent; result.blendOrder = preview.blendOrder
        result.bounds = [extent]+preview.bounds.dropFirst()
        return result
    }
}
