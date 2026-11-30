import Metal
import WorldModel

struct EntityBillboardBuffers: @unchecked Sendable {
    let billboards: [EntityBillboard]
    let buffers: [any MTLBuffer]
    var gpuBytes: Int { buffers.reduce(0) { $0 + max($1.length, $1.allocatedSize) } }
    var byteCount: Int { gpuBytes + billboards.count * MemoryLayout<EntityBillboard>.stride }

    static func prepare(_ billboards: [EntityBillboard], slots: Int, device: any MTLDevice) throws -> Self? {
        guard !billboards.isEmpty else { return nil }
        let length = billboards.count * MemoryLayout<EntityPartTransform>.stride
        let buffers = try (0..<slots).map { _ -> any MTLBuffer in
            guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
                throw WorldError.invalid("Unable to allocate billboard buffers")
            }
            return buffer
        }
        return Self(billboards: billboards, buffers: buffers)
    }

    static func gpuBytes(_ billboards: [EntityBillboard], slots: Int, device: any MTLDevice) -> Int {
        guard !billboards.isEmpty else { return 0 }
        let length = billboards.count * MemoryLayout<EntityPartTransform>.stride
        return slots * device.heapBufferSizeAndAlign(length: length, options: .storageModeShared).size
    }

    func update(slot: Int, forward: SIMD3<Float>, parentYaw: Float = 0) {
        let output = buffers[slot].contents().assumingMemoryBound(to: EntityPartTransform.self)
        for (index, billboard) in billboards.enumerated() {
            output[index] = billboard.transform(toward: forward, parentYaw: parentYaw)
        }
    }

    func transforms(slot: Int) -> UnsafeBufferPointer<EntityPartTransform> {
        UnsafeBufferPointer(start: buffers[slot].contents().assumingMemoryBound(to: EntityPartTransform.self), count: billboards.count)
    }
}
