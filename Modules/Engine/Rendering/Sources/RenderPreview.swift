import Foundation
import Meshing
import Metal
import RenderStyle
import WorldModel

package struct RenderPreview: @unchecked Sendable {
    package let geometry: (buffer: any MTLBuffer, count: Int)?
    package let overlays: (buffer: any MTLBuffer, count: Int)?
    var translucent: (buffer: any MTLBuffer, count: Int)?
    var blendOrder: BlendOrder?
    var billboards: EntityBillboardBuffers?
    var faceOrigins: (buffer: any MTLBuffer, overlays: Int, translucent: Int)? = nil
    package let origin: BlockPosition
    package let entities: Set<Data>
    package let maskedColumns: Set<ColumnAddress>
    package let mask: (buffer: any MTLBuffer, count: UInt32, origin: BlockPosition)
    package let sourceMaskOrigin: BlockPosition?
    package let sourceMaskedColumns: Set<ColumnAddress>
    package let effects: [EntityEffect]
    package let remeshColumns: Set<ColumnAddress>
    package var bounds: [BlockSelection] = []
    func replaces(_ quad: TerrainQuad, at column: ColumnAddress) -> Bool {
        guard quad.shape & RenderMergedShape == 0, mask.count > 0 else { return false }
        let point = BlockPosition(
            x: column.x * 16 + Int(RenderPositionX(quad.position)), y: Int(RenderPositionY(quad.position)),
            z: column.z * 16 + Int(RenderPositionZ(quad.position)))
        let slots = mask.buffer.contents().assumingMemoryBound(to: SIMD4<Int32>.self)
        func contains(_ origin: BlockPosition, tag: Int32) -> Bool {
            guard let x = Int32(exactly: point.x - origin.x), let y = Int32(exactly: point.y - origin.y),
                let z = Int32(exactly: point.z - origin.z)
            else { return false }
            let key = SIMD3(x, y, z)
            var index = Int(PreviewCellMask.hash(key) ^ UInt32(tag - 1)) & (Int(mask.count) - 1)
            for _ in 0..<Int(mask.count) {
                let slot = slots[index]
                if slot.w == 0 { return false }
                if slot.w == tag, SIMD3(slot.x, slot.y, slot.z) == key { return true }
                index = (index + 1) & (Int(mask.count) - 1)
            }
            return false
        }
        return contains(mask.origin, tag: 1) || sourceMaskOrigin.map { contains($0, tag: 2) } == true
    }
    package var byteCount: Int {
        (geometry?.buffer.length ?? 0) + (overlays?.buffer.length ?? 0) + (translucent?.buffer.length ?? 0) + mask.buffer.length + (blendOrder?.byteCount ?? 0)
            + (billboards?.byteCount ?? 0)
            + (faceOrigins?.buffer.length ?? 0)
    }
    package init(
        geometry: (buffer: any MTLBuffer, count: Int)?, overlays: (buffer: any MTLBuffer, count: Int)?, origin: BlockPosition, entities: Set<Data>,
        maskedColumns: Set<ColumnAddress>, mask: (buffer: any MTLBuffer, count: UInt32, origin: BlockPosition), effects: [EntityEffect] = [],
        remeshColumns: Set<ColumnAddress> = [], sourceMaskOrigin: BlockPosition? = nil, sourceMaskedColumns: Set<ColumnAddress> = []
    ) {
        self.geometry = geometry
        self.overlays = overlays
        self.translucent = nil
        self.blendOrder = nil
        self.origin = origin
        self.entities = entities
        self.maskedColumns = maskedColumns
        self.mask = mask
        self.sourceMaskOrigin = sourceMaskOrigin
        self.sourceMaskedColumns = sourceMaskedColumns
        self.effects = effects
        self.remeshColumns = remeshColumns
    }
}

package struct RenderPlacementBody: Sendable {
    private let preview: RenderPreview
    private let size: SIMD3<Int>
    package var byteCount: Int { preview.byteCount }

    package init(_ preview: RenderPreview, size: SIMD3<Int>) {
        self.preview = preview
        self.size = size
    }

    package func placed(at origin: BlockPosition, remeshColumns: Set<ColumnAddress> = [], masksTerrain: Bool = true) -> RenderPreview {
        let delta = SIMD3(origin.x - preview.origin.x, origin.y - preview.origin.y, origin.z - preview.origin.z)
        let extent = BlockSelection(origin, origin + (size &- SIMD3(repeating: 1)))
        var result = RenderPreview(
            geometry: preview.geometry, overlays: preview.overlays, origin: origin, entities: masksTerrain ? preview.entities : [],
            maskedColumns: masksTerrain ? Set(extent.columns).union(preview.sourceMaskedColumns) : [],
            mask: (preview.mask.buffer, masksTerrain ? preview.mask.count : 0, preview.mask.origin + delta),
            effects: preview.effects.map { $0.translated(SIMD3<Double>(delta)) }, remeshColumns: remeshColumns,
            sourceMaskOrigin: preview.sourceMaskOrigin, sourceMaskedColumns: preview.sourceMaskedColumns)
        result.translucent = preview.translucent
        result.blendOrder = preview.blendOrder
        result.billboards = preview.billboards
        result.faceOrigins = preview.faceOrigins
        result.bounds = [extent] + preview.bounds.dropFirst()
        return result
    }
}
