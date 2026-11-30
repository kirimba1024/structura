import Foundation
import Meshing
import Metal
import RenderStyle
import WorldModel

package struct RenderModel: @unchecked Sendable {
    let owner: UUID
    let twoSidedOpaque: Bool
    let opaque: (buffer: any MTLBuffer, count: Int)?
    let translucent: (buffer: any MTLBuffer, count: Int)?
    let overlays: (buffer: any MTLBuffer, count: Int)?
    let billboards: EntityBillboardBuffers?
    let blendOrder: BlendOrder?
    package var byteCount: Int {
        (opaque?.buffer.length ?? 0) + (translucent?.buffer.length ?? 0) + (overlays?.buffer.length ?? 0) + (billboards?.byteCount ?? 0)
            + (blendOrder?.byteCount ?? 0)
    }

    static func prepare(
        _ value: SelectionModel, owner: UUID, device: any MTLDevice,
        allocate: @Sendable ([PreviewVertex]) -> (any MTLBuffer)?, check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try check()
        guard value.opaque.count + value.translucent.count + value.overlays.count <= SelectionModel.faceLimit * 6,
            value.billboards.count <= Int(RenderBillboardLimit), value.billboards.allSatisfy(\.valid)
        else { throw WorldError.invalid("Invalid model geometry or billboards") }
        var twoSidedOpaque = false
        for (section, vertices) in [value.opaque, value.translucent, value.overlays].enumerated() {
            for (index, vertex) in vertices.enumerated() {
                if index & 4095 == 0 { try check() }
                guard let reference = UInt32(exactly: vertex.texture.w), reference <= RenderPreviewIntegerLimit,
                    Int(RenderPreviewBillboard(reference)) <= value.billboards.count
                else { throw WorldError.invalid("Invalid model billboard references") }
                if section == 0 && !twoSidedOpaque, let flags = UInt32(exactly: vertex.position.w), flags & RenderSurfaceTwoSided != 0 {
                    twoSidedOpaque = true
                }
            }
        }
        func buffer(_ vertices: [PreviewVertex]) throws -> (buffer: any MTLBuffer, count: Int)? {
            try check()
            guard !vertices.isEmpty else { return nil }
            guard let buffer = allocate(vertices) else { throw WorldError.invalid("Unable to allocate the selection model") }
            return (buffer, vertices.count)
        }
        let opaque = try buffer(value.opaque)
        let translucent = try buffer(value.translucent)
        let overlays = try buffer(value.overlays)
        let billboards = try EntityBillboardBuffers.prepare(value.billboards, slots: RenderingResources.modelFrameSlots, device: device)
        let order =
            try translucent.map {
                try BlendOrder.preview(
                    value.translucent, buffer: $0.buffer, slots: RenderingResources.modelFrameSlots, device: device, billboards: value.billboards,
                    partitioned: true, check: check)
            } ?? nil
        try check()
        return Self(
            owner: owner, twoSidedOpaque: twoSidedOpaque, opaque: opaque, translucent: translucent, overlays: overlays, billboards: billboards,
            blendOrder: order)
    }
}
