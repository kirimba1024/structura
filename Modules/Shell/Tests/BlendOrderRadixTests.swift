import Concurrency
import Meshing
import Metal
import RenderStyle
import Synchronization
import WorldModel
import XCTest

@testable import Rendering

@MainActor final class BlendOrderRadixTests: XCTestCase {
    func testSeparatedPreviewFacesUseTheSameIntegerSpacesForDepthAndColumnOrder() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let geometry = try XCTUnwrap(device.makeBuffer(length: 8, options: .storageModeShared))
        let order = try XCTUnwrap(
            BlendOrder.prepare(
                centers: [.init(0.125, 0.25, 0.5, 0), .init(0.125, 0.25, 0.5, 0)], sources: [0, 1], geometry: geometry,
                stride: 4, slots: 1, device: device, partitioned: true, faceOrigins: [.zero, .init(59_999_962, 0, 0, 0)]))
        let eye = SIMD3<Double>(29_999_982.625, 2.75, 4.875)
        let space = RenderPreviewSpace(origin: .init(-59_999_965, -2, -4, 1), fraction: .init(-0.625, -0.75, -0.875, 0))
        let frame = CameraFrame(right: .init(1, 0, 0, 0), up: .init(0, 1, 0, 0), forward: .init(0, 0, -1, 0), projection: .init(1, 1, 0.1, 0))
        let columns = BlendColumnOrder(eye: eye, forward: .init(0, 0, -1), parallel: false)
        let sorted = try XCTUnwrap(order.ordered(slot: 0, origin: .zero, camera: frame, columns: columns, space: space))
        let points = [-29_999_983.0, 29_999_979.0].map { SIMD3($0 + 0.125, 0.25, 0.5) - eye }
        let expected = points.map { Float(simd_length_squared($0)) }
        XCTAssertEqual(sorted.count, 2)
        for index in expected.indices {
            XCTAssertEqual(sorted.depths[index], expected[index], accuracy: max(0.00001, expected[index].ulp * 2))
        }
        XCTAssertEqual(Set(sorted.batches.map(\.column)), [.init(x: -1_874_999, z: 0), .init(x: 1_874_998, z: 0)])
    }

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

    func testLargeOrderMatchesComparisonForTiesVisibilityBillboardsAndRotation() throws {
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
            let billboard = index % 11 == 0 ? UInt32(1 << 8) : 0
            return SIMD4(
                Float(shuffled % 17), index.isMultiple(of: 2) ? -Float.zero : .zero, Float(shuffled % 19), Float(bitPattern: UInt32(index % 3) | billboard))
        }
        let billboard = EntityBillboard(orientation: .init(mode: .center, yaw: 0, pitch: 0)).translated(.init(-20, 0, 0))
        let order = try XCTUnwrap(
            BlendOrder.prepare(
                centers: centers, sources: (0..<count).reversed().map(UInt32.init), geometry: geometry, stride: 8, slots: 3, device: device,
                billboards: [billboard]))
        let reference = BlendOrder(
            centers: order.centers, sources: order.sources, geometry: order.geometry, stride: order.stride, buffers: order.buffers,
            stableOrder: [], partitioned: false)
        XCTAssertFalse(order.stableOrder.isEmpty)
        for direction: SIMD4<Float> in [.init(1, 0, 0, 0), .init(0, 1, 0, 0), .init(-0.25, 0.5, 1, 0)] {
            var camera = CameraFrame(right: .init(1, 0, 0, 0), up: .init(0, 1, 0, 0), forward: direction, projection: .init(1, 1, 0.05, 0))
            camera.previewRotation = .init(1, 2, 0, 1)
            let transforms = [billboard.transform(toward: SIMD3(direction.x, direction.y, direction.z))]
            let expected = try transforms.withUnsafeBufferPointer {
                try XCTUnwrap(reference.ordered(slot: 1, origin: .init(-6, 0, 9), camera: camera, visible: { $0 % 7 != 0 }, transforms: $0))
            }
            let actual = try transforms.withUnsafeBufferPointer {
                try XCTUnwrap(order.ordered(slot: 0, origin: .init(-6, 0, 9), camera: camera, visible: { $0 % 7 != 0 }, transforms: $0))
            }
            func indices(_ draw: BlendDraw) -> [UInt32] {
                Array(UnsafeBufferPointer(start: draw.buffer.contents().assumingMemoryBound(to: UInt32.self), count: draw.count))
            }
            XCTAssertEqual(indices(actual), indices(expected))
            XCTAssertEqual(actual.depths, expected.depths)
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
        let first = try indices(order.ordered(slot: 0, origin: origin, camera: camera(.init(0, 0, 1, 0)), reuse: .terrain))
        XCTAssertEqual(try indices(reference.ordered(slot: 0, origin: origin, camera: camera(.init(1, 0, 0, 0)))), first)
        XCTAssertEqual(try indices(order.ordered(slot: 1, origin: origin, camera: camera(.init(1, 0, 0, 0)), reuse: .terrain)), first)
        let close = origin + SIMD3(0.5, 0, 0)
        XCTAssertEqual(
            try indices(order.ordered(slot: 2, origin: close, camera: camera(.init(0, -1, 0, 0)), reuse: .terrain)),
            try indices(reference.ordered(slot: 1, origin: close, camera: camera(.init(0, -1, 0, 0)))))
        let moved = origin + SIMD3(3, 0, -2)
        XCTAssertEqual(
            try indices(order.ordered(slot: 0, origin: moved, camera: camera(.init(0, 0, 1, 0)), reuse: .terrain)),
            try indices(reference.ordered(slot: 1, origin: moved, camera: camera(.init(0, 0, 1, 0)))))
        XCTAssertEqual(
            try indices(order.ordered(slot: 1, origin: moved, camera: camera(.init(0, -1, 0, 0), parallel: true), reuse: .terrain)),
            try indices(reference.ordered(slot: 2, origin: moved, camera: camera(.init(0, -1, 0, 0), parallel: true))))
    }

    func testTerrainReuseKeepsCertifiedMovesAndReordersAcrossTheBisector() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let geometry = try XCTUnwrap(device.makeBuffer(length: 8, options: .storageModeShared))
        let words = geometry.contents().assumingMemoryBound(to: UInt32.self)
        words[0] = 0
        words[1] = 1
        let centers: [SIMD4<Float>] = [.init(7.5, 4.5, 7.6, 0), .init(7.75, 4.5, 7.5, 0)]
        let order = try XCTUnwrap(BlendOrder.prepare(centers: centers, sources: [0, 1], geometry: geometry, stride: 4, slots: 3, device: device))
        let camera = CameraFrame(right: .init(1, 0, 0, 0), up: .init(0, 1, 0, 0), forward: .init(0, 0, 1, 0), projection: .init(1, 1, 0.05, 0))
        func check(_ x: Float, slot: Int, expected: [UInt32]) throws {
            let draw = try XCTUnwrap(order.ordered(slot: slot, origin: SIMD3(-x, -4.5, -4), camera: camera, reuse: .terrain))
            XCTAssertEqual(Array(UnsafeBufferPointer(start: draw.buffer.contents().assumingMemoryBound(to: UInt32.self), count: 2)), expected)
        }
        try check(6.45, slot: 0, expected: [0, 1])
        let version = order.cache.version
        XCTAssertGreaterThan(order.cache.movementRadius, 0.002)
        try check(6.451, slot: 1, expected: [0, 1])
        XCTAssertEqual(order.cache.version, version)
        try check(5.95, slot: 2, expected: [1, 0])
        XCTAssertNotEqual(order.cache.version, version)
    }

    func testTerrainOrderMatchesFreshSortAcrossLocalAndReversedMovesWithDepthTies() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let count = 384
        let geometry = try XCTUnwrap(device.makeBuffer(length: count * 4, options: .storageModeShared))
        let words = geometry.contents().assumingMemoryBound(to: UInt32.self)
        let centers = (0..<count).map { index -> SIMD4<Float> in
            words[index] = UInt32(count - index)
            return SIMD4(Float(index / 3 % 16), Float(index / 48), Float(index / 12 % 4), 0)
        }
        let sources = centers.indices.map(UInt32.init)
        func prepare() throws -> BlendOrder {
            try XCTUnwrap(BlendOrder.prepare(centers: centers, sources: sources, geometry: geometry, stride: 4, slots: 3, device: device))
        }
        let reused = try prepare()
        let fresh = try prepare()
        let camera = CameraFrame(right: .init(1, 0, 0, 0), up: .init(0, 1, 0, 0), forward: .init(0, 0, 1, 0), projection: .init(1, 1, 0.05, 0))
        let origins: [SIMD3<Float>] = [.init(-16, 0, 34), .init(-16, 0.125, 33.75), .init(16, 0, -34), .init(-8, -2, 2), .init(-510, 128, 256)]
        func indices(_ draw: BlendDraw?) throws -> [UInt32] {
            let draw = try XCTUnwrap(draw)
            return Array(UnsafeBufferPointer(start: draw.buffer.contents().assumingMemoryBound(to: UInt32.self), count: draw.count))
        }
        for (i, origin) in origins.enumerated() {
            XCTAssertEqual(
                try indices(reused.ordered(slot: i % 3, origin: origin, camera: camera, reuse: .terrain)),
                try indices(fresh.ordered(slot: i % 3, origin: origin, camera: camera)))
        }
    }

    func testStationaryTerrainReuseKeepsExactDepthsAcrossSlotsSmallMovesMasksAndProjectionChanges() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let count = 512
        let geometry = try XCTUnwrap(device.makeBuffer(length: count * 4, options: .storageModeShared))
        let words = geometry.contents().assumingMemoryBound(to: UInt32.self)
        let centers = (0..<count).map { index -> SIMD4<Float> in
            words[index] = UInt32(index)
            return .init(Float(index % 16), Float(index / 256), Float(index / 16 % 16), 0)
        }
        func prepared() throws -> BlendOrder {
            try XCTUnwrap(BlendOrder.prepare(centers: centers, sources: (0..<count).map(UInt32.init), geometry: geometry, stride: 4, slots: 3, device: device))
        }
        let order = try prepared()
        let reference = try prepared()
        var camera = CameraFrame(right: .init(1, 0, 0, 0), up: .init(0, 1, 0, 0), forward: .init(0, 0, 1, 0), projection: .init(1, 1, 0.05, 0))
        let origin = SIMD3<Float>(-6, -3, 9)
        func verify(_ actual: BlendDraw?, _ expected: BlendDraw?) throws {
            let actual = try XCTUnwrap(actual)
            let expected = try XCTUnwrap(expected)
            XCTAssertEqual(actual.count, expected.count)
            XCTAssertEqual(actual.depths, expected.depths)
            XCTAssertEqual(
                Array(UnsafeBufferPointer(start: actual.buffer.contents().assumingMemoryBound(to: UInt32.self), count: actual.count)),
                Array(UnsafeBufferPointer(start: expected.buffer.contents().assumingMemoryBound(to: UInt32.self), count: expected.count)))
        }
        let bytes = order.byteCount
        for (index, offset) in [Float(0), 0, 0, 0.125, 0.125, 0.25, 0, 0].enumerated() {
            let eye = origin + SIMD3(offset, 0, 0)
            let version = order.cache.version
            let previousEye = order.cache.eye
            try verify(
                order.ordered(slot: index % 3, origin: eye, camera: camera, reuse: .stationary),
                reference.ordered(slot: index % 3, origin: eye, camera: camera))
            XCTAssertEqual(order.cache.version, version + (previousEye == eye ? 0 : 1))
            XCTAssertEqual(order.byteCount, bytes)
        }
        for parallel in [false, true] {
            camera.flags = parallel ? RenderOrthographicProjection : 0
            try verify(
                order.ordered(slot: 1, origin: origin, camera: camera, visible: { $0 % 3 != 0 }, reuse: .stationary),
                reference.ordered(slot: 1, origin: origin, camera: camera, visible: { $0 % 3 != 0 }))
            XCTAssertNil(order.cache.eye)
            for slot in 0..<3 {
                try verify(
                    order.ordered(slot: slot, origin: origin, camera: camera, reuse: .stationary),
                    reference.ordered(slot: slot, origin: origin, camera: camera))
            }
        }
        camera.flags = 0
        for slot in 0..<3 {
            try verify(
                order.ordered(slot: slot, origin: origin, camera: camera, reuse: .stationary),
                reference.ordered(slot: slot, origin: origin, camera: camera))
        }
    }
}
