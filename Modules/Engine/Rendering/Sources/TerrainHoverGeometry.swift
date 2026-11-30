import Foundation
import Metal
import Voxel

struct TerrainHoverGeometry {
    struct Buffer {
        let id: UUID
        let buffer: any MTLBuffer
        let raised: Int
        let lowered: Int
        var loweredOffset: Int { raised * MemoryLayout<SIMD4<Float>>.stride }
    }

    private(set) var value: Buffer?
    private(set) var uploads = 0
    private var attempted: UUID?
    var byteCount: Int { value?.buffer.length ?? 0 }

    mutating func prepare(_ cursor: BrushCursor?, device: any MTLDevice) {
        guard let terrain = cursor?.terrain else {
            clear()
            return
        }
        guard case .forecast(let outline) = terrain, outline.id != attempted else { return }
        attempted = outline.id
        value = nil
        let raised = outline.raised.count
        let lowered = outline.lowered.count
        let stride = MemoryLayout<SIMD4<Float>>.stride
        let total = raised + lowered
        guard total > 0, total <= BrushStrokeOutline.pointLimit,
            let buffer = device.makeBuffer(length: total * stride, options: .storageModeShared)
        else { return }
        let destination = buffer.contents()
        outline.raised.withUnsafeBytes { bytes in
            if let start = bytes.baseAddress, !bytes.isEmpty { destination.copyMemory(from: start, byteCount: bytes.count) }
        }
        outline.lowered.withUnsafeBytes { bytes in
            if let start = bytes.baseAddress, !bytes.isEmpty {
                destination.advanced(by: raised * stride).copyMemory(from: start, byteCount: bytes.count)
            }
        }
        value = Buffer(id: outline.id, buffer: buffer, raised: raised, lowered: lowered)
        uploads += 1
    }

    mutating func clear() {
        attempted = nil
        value = nil
    }
}
