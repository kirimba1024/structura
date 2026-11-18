import Concurrency
import Meshing
import Metal
import RenderStyle
import Synchronization
import WorldModel
import XCTest

@testable import Rendering

@MainActor final class BlendOrderRadixTests: XCTestCase {
    func testCancellingPreparationDuringSecondarySortReleasesTheWorker() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let count = 65_536
        let pool = WorkPool(name: "Transparency preparation cancellation", count: 1)
        let entered = expectation(description: "Secondary order sorting entered")
        let stopped = expectation(description: "Secondary sort worker released")
        let release = DispatchSemaphore(value: 0)
        let calls = Mutex(0)
        defer { release.signal() }
        let task = Task {
            try await pool.runCancellable { check in
                defer { stopped.fulfill() }
                let geometry = try XCTUnwrap(device.makeBuffer(length: count * 4, options: .storageModeShared))
                let words = geometry.contents().assumingMemoryBound(to: UInt32.self)
                let centers = (0..<count).map { index -> SIMD4<Float> in
                    words[index] = UInt32(index)
                    let value = index * 4051 % count
                    return .init(Float(value % 257), Float(value / 257 % 17), Float(value / 4369), 0)
                }
                defer {
                    withExtendedLifetime(geometry) {
                        XCTAssertTrue((0..<count).allSatisfy { words[$0] == UInt32($0) })
                    }
                }
                return try BlendOrder.prepare(
                    centers: centers, sources: (0..<count).map(UInt32.init), geometry: geometry, stride: 4, slots: 3, device: device
                ) {
                    if calls.withLock({
                        $0 += 1
                        return $0 == 64
                    }) {
                        entered.fulfill()
                        release.wait()
                    }
                    try check()
                }
            }
        }
        await fulfillment(of: [entered], timeout: 3)
        task.cancel()
        release.signal()
        do {
            _ = try await task.value
            XCTFail("Cancelled transparency preparation returned an order")
        } catch is CancellationError {}
        await fulfillment(of: [stopped], timeout: 3)
        let next = try await pool.run { 42 }
        XCTAssertEqual(next, 42)
    }

    func testLargeOrderMatchesComparisonForTiesHurtVisibilityMotionAndRotation() throws {
        for count in [256, 32_768] { try verifyOrder(count: count) }
    }

    private func verifyOrder(count: Int) throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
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
            stableOrder: [], partitioned: false)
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
                XCTAssertEqual(actual.depths, expected.depths)
                XCTAssertEqual(actual.runs.map(\.range), expected.runs.map(\.range))
                XCTAssertEqual(actual.runs.map(\.hurt), expected.runs.map(\.hurt))
            }
        }
    }

    func testTerrainOrderIgnoresRotationAndIsReusedUntilTheCameraMoves() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let count = 96
        let geometry = try XCTUnwrap(device.makeBuffer(length: count * 8, options: .storageModeShared))
        let centers = (0..<count).map { SIMD4<Float>(Float($0 % 16), Float($0 / 16), Float($0 * 7 % 16), 0) }
        func prepared() throws -> BlendOrder {
            try XCTUnwrap(BlendOrder.prepare(centers: centers, sources: (0..<count).map(UInt32.init), geometry: geometry, stride: 8, slots: 3, device: device))
        }
        let order = try prepared()
        let reference = try prepared()
        func camera(_ forward: SIMD4<Float>, parallel: Bool = false) -> CameraFrame {
            var camera = CameraFrame(right: .init(1, 0, 0, 0), up: .init(0, 1, 0, 0), forward: forward, projection: .init(1, 1, 0.05, 0))
            if parallel { camera.flags |= RenderOrthographicProjection }
            return camera
        }
        func indices(_ draw: BlendDraw?) throws -> [UInt32] {
            let draw = try XCTUnwrap(draw)
            return Array(UnsafeBufferPointer(start: draw.buffer.contents().assumingMemoryBound(to: UInt32.self), count: draw.count))
        }
        let origin = SIMD3<Float>(-6, -3, 9)
        let first = try indices(order.ordered(slot: 0, origin: origin, camera: camera(.init(0, 0, 1, 0)), reuse: true))
        XCTAssertEqual(try indices(reference.ordered(slot: 0, origin: origin, camera: camera(.init(1, 0, 0, 0)))), first)
        XCTAssertEqual(try indices(order.ordered(slot: 1, origin: origin, camera: camera(.init(1, 0, 0, 0)), reuse: true)), first)
        XCTAssertEqual(try indices(order.ordered(slot: 2, origin: origin + .init(0.5, 0, 0), camera: camera(.init(0, -1, 0, 0)), reuse: true)), first)
        let moved = origin + SIMD3(3, 0, -2)
        XCTAssertEqual(
            try indices(order.ordered(slot: 0, origin: moved, camera: camera(.init(0, 0, 1, 0)), reuse: true)),
            try indices(reference.ordered(slot: 1, origin: moved, camera: camera(.init(0, 0, 1, 0)))))
        XCTAssertEqual(
            try indices(order.ordered(slot: 1, origin: moved, camera: camera(.init(0, -1, 0, 0), parallel: true), reuse: true)),
            try indices(reference.ordered(slot: 2, origin: moved, camera: camera(.init(0, -1, 0, 0), parallel: true))))
    }
}
