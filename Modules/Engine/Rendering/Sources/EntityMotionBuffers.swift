import Foundation
import Meshing
import Metal
import WorldModel

struct EntityMotionBuffers: @unchecked Sendable {
    let motions: [EntityPartMotion]
    let buffers: [any MTLBuffer]
    let colors: [any MTLBuffer]?
    var gpuBytes: Int {
        buffers.reduce(0) { $0 + max($1.length, $1.allocatedSize) } + (colors?.reduce(0) { $0 + max($1.length, $1.allocatedSize) } ?? 0)
    }
    var byteCount: Int { gpuBytes + motions.reduce(0) { $0 + $1.byteCount } }

    static func prepare(_ motions: [EntityPartMotion], slots: Int, device: any MTLDevice) throws -> Self? {
        guard !motions.isEmpty else { return nil }
        func allocate(_ stride: Int) throws -> [any MTLBuffer] {
            try (0..<slots).map { _ -> any MTLBuffer in
                guard let buffer = device.makeBuffer(length: motions.count * stride, options: .storageModeShared) else {
                    throw WorldError.invalid("Unable to allocate entity animation buffers")
                }
                return buffer
            }
        }
        return try Self(
            motions: motions, buffers: allocate(MemoryLayout<EntityPartTransform>.stride),
            colors: motions.contains(where: \.hasColorAnimation) ? allocate(MemoryLayout<UInt32>.stride) : nil)
    }

    static func gpuBytes(_ motions: [EntityPartMotion], slots: Int, device: any MTLDevice) -> Int {
        guard !motions.isEmpty else { return 0 }
        let matrices = device.heapBufferSizeAndAlign(length: motions.count * MemoryLayout<EntityPartTransform>.stride, options: .storageModeShared).size
        let colors =
            motions.contains(where: \.hasColorAnimation)
            ? device.heapBufferSizeAndAlign(length: motions.count * MemoryLayout<UInt32>.stride, options: .storageModeShared).size : 0
        return slots * (matrices + colors)
    }

    func sample(
        slot: Int, at time: Double, enabled: Bool = true, clip: EntityAnimationID = .idle, clipTime: Double? = nil, forward: SIMD3<Float>? = nil,
        parentYaw: Float = 0
    ) {
        let output = buffers[slot].contents().assumingMemoryBound(to: EntityPartTransform.self)
        EntityMotion.sample(
            motions, at: time, clip: enabled ? clip : .still, clipTime: clipTime, forward: forward, parentYaw: parentYaw,
            into: UnsafeMutableBufferPointer(start: output, count: motions.count))
        if let colors {
            let output = colors[slot].contents().assumingMemoryBound(to: UInt32.self)
            for (index, motion) in motions.enumerated() {
                output[index] = EntityMotion.color(motion, at: time, clip: enabled ? clip : .still, clipTime: clipTime) ?? 0
            }
        }
    }

    func transforms(slot: Int) -> UnsafeBufferPointer<EntityPartTransform> {
        UnsafeBufferPointer(start: buffers[slot].contents().assumingMemoryBound(to: EntityPartTransform.self), count: motions.count)
    }
}
