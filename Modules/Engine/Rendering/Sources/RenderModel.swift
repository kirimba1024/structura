import Foundation
import Meshing
import Metal
import RenderStyle
import WorldModel

package struct RenderModel: @unchecked Sendable {
    let owner: UUID
    let opaque: (buffer: any MTLBuffer,count: Int)?
    let translucent: (buffer: any MTLBuffer,count: Int)?
    let overlays: (buffer: any MTLBuffer,count: Int)?
    let motions: (any MTLBuffer)?
    let blendOrder: BlendOrder?
    package var byteCount: Int { (opaque?.buffer.length ?? 0)+(translucent?.buffer.length ?? 0)+(overlays?.buffer.length ?? 0)+(motions?.length ?? 0)+(blendOrder?.byteCount ?? 0) }

    static func prepare(_ value: SelectionModel,owner: UUID,device: any MTLDevice,
                        allocate: @Sendable ([PreviewVertex]) -> (any MTLBuffer)?,check: @Sendable () throws -> Void = {}) throws -> Self {
        try check()
        guard value.opaque.count+value.translucent.count+value.overlays.count <= SelectionModel.faceLimit*6,
              value.motions.count <= Int(RenderMotionLimit),value.motions.allSatisfy(\.valid) else { throw WorldError.invalid("Invalid model geometry or motion") }
        let maximumReference = Float((value.motions.count<<Int(RenderPreviewMotionShift))|Int(RenderPreviewMetadataMask))
        for vertices in [value.opaque,value.translucent,value.overlays] {
            for (index,vertex) in vertices.enumerated() {
                if index & 4095 == 0 { try check() }
                guard vertex.texture.w.isFinite,vertex.texture.w >= 0,vertex.texture.w <= maximumReference else { throw WorldError.invalid("Invalid model motion references") }
            }
        }
        func buffer(_ vertices: [PreviewVertex]) throws -> (buffer: any MTLBuffer,count: Int)? {
            try check()
            guard !vertices.isEmpty else { return nil }
            guard let buffer = allocate(vertices) else { throw WorldError.invalid("Unable to allocate the selection model") }
            return (buffer,vertices.count)
        }
        let opaque = try buffer(value.opaque),translucent = try buffer(value.translucent),overlays = try buffer(value.overlays)
        var motions: (any MTLBuffer)?
        if !value.motions.isEmpty {
            try check()
            guard let ready = value.motions.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!,length: $0.count,options: .storageModeShared) }) else { throw WorldError.invalid("Unable to allocate model motion") }
            motions = ready
        }
        let order = try translucent.map { try BlendOrder.preview(value.translucent,buffer: $0.buffer,slots: RenderingResources.modelFrameSlots,device: device,motions: value.motions,check: check) } ?? nil
        try check()
        return Self(owner: owner,opaque: opaque,translucent: translucent,overlays: overlays,motions: motions,blendOrder: order)
    }
}
