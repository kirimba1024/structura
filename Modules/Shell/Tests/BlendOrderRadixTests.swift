import Meshing
import Metal
import RenderStyle
import WorldModel
import XCTest

@testable import Rendering

@MainActor final class BlendOrderRadixTests: XCTestCase {
    func testLargeOrderMatchesComparisonForTiesHurtVisibilityMotionAndRotation() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let count = 32_768
        let geometry = try XCTUnwrap(device.makeBuffer(length: count * 8, options: .storageModeShared))
        let words = geometry.contents().assumingMemoryBound(to: UInt32.self)
        let centers = (0..<count).map { index -> SIMD4<Float> in
            words[index * 2] = UInt32(index % 13)
            words[index * 2 + 1] = UInt32(count - index)
            let shuffled = index * 31 % count
            let motion = index % 11 == 0 ? UInt32(1 << 8) : 0
            return SIMD4(
                Float(shuffled % 17), index.isMultiple(of: 2) ? -Float.zero : .zero, Float(shuffled % 19), Float(bitPattern: UInt32(index % 3) | motion))
        }
        let motion = EntityPartMotion(pivot: .init(-20, 0, 0), axis: .init(0, 1, 0), amplitude: 0.4)
        let order = try XCTUnwrap(
            BlendOrder.prepare(
                centers: centers, sources: (0..<count).reversed().map(UInt32.init), geometry: geometry, stride: 8, slots: 3, device: device, motions: [motion]))
        let reference = BlendOrder(
            centers: order.centers, sources: order.sources, geometry: order.geometry, stride: order.stride, buffers: order.buffers,
            motionCount: order.motionCount,
            stableOrder: [])
        XCTAssertFalse(order.stableOrder.isEmpty)
        for direction: SIMD4<Float> in [.init(1, 0, 0, 0), .init(0, 1, 0, 0), .init(-0.25, 0.5, 1, 0)] {
            var camera = CameraFrame(right: .init(1, 0, 0, 0), up: .init(0, 1, 0, 0), forward: direction, projection: .init(1, 1, 0.05, 0))
            camera.flags |= RenderEntityAnimation
            camera.previewRotation = .init(1, 2, 0, 1)
            for hurt: Range<Int>? in [nil, 100..<400] {
                let transforms = [EntityMotion.sample(motion, at: 1.4)]
                let expected = try transforms.withUnsafeBufferPointer {
                    try XCTUnwrap(reference.ordered(slot: 1, origin: .init(-6, 0, 9), camera: camera, visible: { $0 % 7 != 0 }, hurt: hurt, transforms: $0))
                }
                let actual = try transforms.withUnsafeBufferPointer {
                    try XCTUnwrap(order.ordered(slot: 0, origin: .init(-6, 0, 9), camera: camera, visible: { $0 % 7 != 0 }, hurt: hurt, transforms: $0))
                }
                func indices(_ draw: BlendDraw) -> [UInt32] {
                    Array(UnsafeBufferPointer(start: draw.buffer.contents().assumingMemoryBound(to: UInt32.self), count: draw.count))
                }
                XCTAssertEqual(indices(actual), indices(expected))
                XCTAssertEqual(actual.depth, expected.depth)
                XCTAssertEqual(actual.runs.map(\.range), expected.runs.map(\.range))
                XCTAssertEqual(actual.runs.map(\.hurt), expected.runs.map(\.hurt))
            }
        }
    }
}
