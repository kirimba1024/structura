import Foundation
import Meshing
import Metal
import WorldModel

struct EntityMotionBuffers: @unchecked Sendable {
    let motions: [EntityPartMotion]
    let buffers: [any MTLBuffer]
    var gpuBytes: Int { buffers.reduce(0) { $0 + max($1.length, $1.allocatedSize) } }
    var byteCount: Int { gpuBytes + motions.reduce(0) { $0 + $1.byteCount } }

    static func prepare(_ motions: [EntityPartMotion], slots: Int, device: any MTLDevice) throws -> Self? {
        guard !motions.isEmpty else { return nil }
        let buffers = try (0..<slots).map { _ -> any MTLBuffer in
            guard let buffer = device.makeBuffer(length: motions.count * MemoryLayout<EntityPartTransform>.stride, options: .storageModeShared) else {
                throw WorldError.invalid("Unable to allocate entity animation transforms")
            }
            return buffer
        }
        return Self(motions: motions, buffers: buffers)
    }

    static func gpuBytes(count: Int, slots: Int, device: any MTLDevice) -> Int {
        count == 0 ? 0 : slots * device.heapBufferSizeAndAlign(length: count * MemoryLayout<EntityPartTransform>.stride, options: .storageModeShared).size
    }

    func sample(
        slot: Int, at time: Double, enabled: Bool = true, clip: EntityAnimationID = .idle, clipTime: Double? = nil, forward: SIMD3<Float>? = nil,
        parentYaw: Float = 0
    ) {
        let output = buffers[slot].contents().assumingMemoryBound(to: EntityPartTransform.self)
        EntityMotion.sample(
            motions, at: time, clip: enabled ? clip : .still, clipTime: clipTime, forward: forward, parentYaw: parentYaw,
            into: UnsafeMutableBufferPointer(start: output, count: motions.count))
    }

    func transforms(slot: Int) -> UnsafeBufferPointer<EntityPartTransform> {
        UnsafeBufferPointer(start: buffers[slot].contents().assumingMemoryBound(to: EntityPartTransform.self), count: motions.count)
    }
}
