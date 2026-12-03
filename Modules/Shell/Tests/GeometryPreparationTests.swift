import Assets
import Darwin
import Meshing
import Metal
import QuartzCore
import RenderStyle
import Rendering
import Synchronization
import WorldModel
import XCTest

final class GeometryPreparationTests: XCTestCase {
    func testUnchangedColumnAdvancesWithTheReplacementAndRemovalWithoutUploading() async throws {
        let (renderer, allocator, _) = try fixture()
        let a = ColumnAddress(x: 0, z: 0)
        let b = a.offset(1, 0)
        let c = a.offset(2, 0)
        var same = packet(a, count: 8192)
        same.renderIdentity = UUID()
        let replacement = packet(b, count: 8192)
        let initial = [same, packet(b, count: 4096), packet(c, count: 4096)]
        _ = await renderer.retain([a, b, c], revision: 1)
        _ = try await renderer.install(initial, documentRevision: 0)
        let before = allocator.copiedBytes
        await renderer.invalidate([a, b, c], documentRevision: 1)
        let revision = try await renderer.install([same, replacement], removing: [c], documentRevision: 1)
        XCTAssertEqual(revision, 1)
        XCTAssertEqual(allocator.copiedBytes - before, replacement.byteCount)
        let retained = await renderer.retain([a, b, c], revision: 2)
        XCTAssertEqual(retained, [a, b])
        if let output = ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] {
            let root = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let report = [
                "pid": Int(getpid()), "full_upload_bytes": same.byteCount + replacement.byteCount,
                "actual_upload_bytes": allocator.copiedBytes - before, "reused_columns": 1, "removed_columns": 1,
            ]
            try JSONEncoder().encode(report).write(to: root.appendingPathComponent("local-replacement-upload.json"))
        }
        await renderer.finish()
    }

    func testFramesContinueDuringTerrainPreviewAndIsolationPreparation() async throws {
        for kind in 0..<3 {
            let (renderer, allocator, texture) = try fixture()
            let address = ColumnAddress(x: 0, z: 0)
            let packet = packet(address)
            _ = await renderer.retain([address], revision: 1)
            _ = try await renderer.install([packet], documentRevision: 0)
            let frame = frame(texture)
            let before = try await Self.image(renderer, frame)
            let entered = expectation(description: "Geometry allocation entered")
            let release = allocator.hold(entered)
            defer { release.signal() }
            let preparing = Task {
                switch kind {
                case 0: return try await renderer.install([packet], documentRevision: 1) != nil
                case 1: return try await renderer.preparePreview(PreviewGeometry(vertices: [], origin: .zero, changedCells: 1, replacedBlocks: [.zero])) != nil
                default: return try await renderer.prepareIsolation([packet]).byteCount == packet.byteCount
                }
            }
            await fulfillment(of: [entered], timeout: 5)
            let completed = expectation(description: "Frame completed while geometry allocation is held")
            let drawing = Task {
                let pixels = try await Self.image(renderer, frame)
                XCTAssertEqual(pixels, before)
                completed.fulfill()
            }
            await fulfillment(of: [completed], timeout: 1)
            release.signal()
            let prepared = try await preparing.value
            XCTAssertTrue(prepared)
            try await drawing.value
            await renderer.finish()
        }
    }

    func testInvalidationDuringPreparationRejectsTheWholeOldGroup() async throws {
        let (renderer, allocator, _) = try fixture()
        let a = ColumnAddress(x: 0, z: 0)
        let b = a.offset(1, 0)
        let packets = [packet(a), packet(b)]
        _ = await renderer.retain([a, b], revision: 1)
        _ = try await renderer.install(packets, documentRevision: 0)
        let before = await renderer.bytes
        let entered = expectation(description: "Old group preparing")
        let release = allocator.hold(entered)
        defer { release.signal() }
        let preparing = Task { try await renderer.install(packets, documentRevision: 1) }
        await fulfillment(of: [entered], timeout: 5)
        await renderer.invalidate([b], documentRevision: 2)
        release.signal()
        let rejected = try await preparing.value
        XCTAssertNil(rejected)
        let after = await renderer.bytes
        XCTAssertEqual(after, before)
        let current = try await renderer.install(packets, documentRevision: 2)
        XCTAssertEqual(current, 1)
        await renderer.finish()
    }

    func testChangingDemandDuringPreparationDoesNotResurrectAnEvictedColumn() async throws {
        let (renderer, allocator, _) = try fixture()
        let a = ColumnAddress(x: 0, z: 0)
        let b = a.offset(1, 0)
        let packets = [packet(a), packet(b)]
        _ = await renderer.retain([a, b], revision: 1)
        let entered = expectation(description: "Old demand preparing")
        let release = allocator.hold(entered)
        defer { release.signal() }
        let preparing = Task { try await renderer.install(packets, documentRevision: 0) }
        await fulfillment(of: [entered], timeout: 5)
        _ = await renderer.retain([b], revision: 2)
        release.signal()
        let revision = try await preparing.value
        XCTAssertEqual(revision, 2)
        let resident = await renderer.retain([a, b], revision: 3)
        XCTAssertEqual(resident, [b])
        let bytes = await renderer.bytes
        XCTAssertEqual(bytes, packets[1].byteCount)
        await renderer.finish()
    }

    func testPartialAllocationFailurePreservesTheInstalledGroup() async throws {
        let (renderer, allocator, texture) = try fixture()
        let a = ColumnAddress(x: 0, z: 0)
        let b = a.offset(1, 0)
        let packets = [packet(a), packet(b)]
        _ = await renderer.retain([a, b], revision: 1)
        _ = try await renderer.install(packets, documentRevision: 0)
        let before = try await Self.image(renderer, frame(texture))
        let bytes = await renderer.bytes
        allocator.next {
            allocator.next { false }
            return true
        }
        do {
            _ = try await renderer.install(packets, documentRevision: 1)
            XCTFail("A failed allocation must reject the complete replacement")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Metal geometry allocation failed"))
        }
        let after = try await Self.image(renderer, frame(texture))
        let currentBytes = await renderer.bytes
        XCTAssertEqual(after, before)
        XCTAssertEqual(currentBytes, bytes)
        await renderer.finish()
    }

    func testCancelledPreparationDoesNotInstallItsBuffers() async throws {
        let (renderer, allocator, _) = try fixture()
        let address = ColumnAddress(x: 0, z: 0)
        let packet = packet(address)
        _ = await renderer.retain([address], revision: 1)
        let entered = expectation(description: "Cancelled allocation entered")
        let release = allocator.hold(entered)
        defer { release.signal() }
        let preparing = Task { try await renderer.install([packet], documentRevision: 0) }
        await fulfillment(of: [entered], timeout: 5)
        preparing.cancel()
        release.signal()
        do {
            _ = try await preparing.value
            XCTFail("Cancelled geometry must not be installed")
        } catch is CancellationError {
        }
        let bytes = await renderer.bytes
        XCTAssertEqual(bytes, 0)
        await renderer.finish()
    }

    func testQueuedPreparationRechecksTheBudgetBeforeAllocating() async throws {
        let a = ColumnAddress(x: 0, z: 0)
        let b = a.offset(1, 0)
        let first = packet(a)
        let second = packet(b)
        let (renderer, allocator, _) = try fixture(byteLimit: first.byteCount)
        _ = await renderer.retain([a, b], revision: 1)
        let entered = expectation(description: "First replacement preparing")
        let release = allocator.hold(entered)
        defer { release.signal() }
        let preparing = Task { try await renderer.install([first], documentRevision: 0) }
        await fulfillment(of: [entered], timeout: 5)
        let allocations = Mutex(0)
        allocator.next {
            allocations.withLock { $0 += 1 }
            return true
        }
        let queued = Task { try await renderer.install([second], documentRevision: 0) }
        release.signal()
        _ = try await preparing.value
        do {
            _ = try await queued.value
            XCTFail("Queued preparation must respect the budget after preceding replacements")
        } catch WorldError.invalid(let message) {
            XCTAssertTrue(message.contains("memory budget"), message)
        }
        XCTAssertEqual(allocations.withLock { $0 }, 0)
        let bytes = await renderer.bytes
        XCTAssertEqual(bytes, first.byteCount)
        await renderer.finish()
    }

    func testFinishWaitsForPreparationAndRejectsItsLateResult() async throws {
        let (renderer, allocator, _) = try fixture()
        let address = ColumnAddress(x: 0, z: 0)
        let packet = packet(address)
        _ = await renderer.retain([address], revision: 1)
        let entered = expectation(description: "Retiring allocation entered")
        let release = allocator.hold(entered)
        defer { release.signal() }
        let preparing = Task { try await renderer.install([packet], documentRevision: 0) }
        await fulfillment(of: [entered], timeout: 5)
        let finished = expectation(description: "Finish waits for preparation")
        finished.isInverted = true
        let stopping = Task {
            await renderer.finish()
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 0.05)
        release.signal()
        let accepted = try await preparing.value
        XCTAssertNil(accepted)
        await stopping.value
        let bytes = await renderer.bytes
        XCTAssertEqual(bytes, 0)
    }

    func testFinishAlsoWaitsForAnAlreadyCancelledRunningAllocator() async throws {
        let (renderer, allocator, _) = try fixture()
        let address = ColumnAddress(x: 0, z: 0)
        let packet = packet(address)
        _ = await renderer.retain([address], revision: 1)
        let entered = expectation(description: "Running allocator entered")
        let release = allocator.hold(entered)
        defer { release.signal() }
        let preparing = Task { try await renderer.install([packet], documentRevision: 0) }
        await fulfillment(of: [entered], timeout: 5)
        preparing.cancel()
        let finished = expectation(description: "Finish must wait for the cancelled allocator too")
        finished.isInverted = true
        let stopping = Task {
            await renderer.finish()
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 0.05)
        release.signal()
        do {
            let accepted = try await preparing.value
            XCTAssertNil(accepted)
        } catch is CancellationError {
        }
        await stopping.value
        let bytes = await renderer.bytes
        XCTAssertEqual(bytes, 0)
    }

    func testOptionalFrameAvailabilityDuringRealBufferCopies() async throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE"] == "1",
            let output = ProcessInfo.processInfo.environment["STRUCTURA_GEOMETRY_MEASUREMENT_OUTPUT"]
        else {
            throw XCTSkip("Explicit Release measurement of resource preparation and offscreen frame availability")
        }
        #if DEBUG
            throw XCTSkip("Resource preparation measurements require Release")
        #else
            var results: [[String: Any]] = []
            for count in [1, 65_536, 1_048_576] {
                let (renderer, allocator, texture) = try fixture()
                let visible = packet(.init(x: 0, z: 0))
                let distant = ColumnAddress(x: 128, z: 0)
                let large = packet(distant, count: count)
                _ = await renderer.retain([visible.address, distant], revision: 1)
                _ = try await renderer.install([visible, large], documentRevision: 0)
                let submission = frame(texture)
                let expected = try await Self.image(renderer, submission)
                for cycle in 0..<6 {
                    let entered = expectation(description: "Measured allocation entered")
                    let release = allocator.hold(entered)
                    let replacement = large
                    let preparing = Task { try await renderer.install([replacement], documentRevision: UInt64(cycle + 1)) }
                    await fulfillment(of: [entered], timeout: 5)
                    let encoded = Mutex(0.0)
                    let started = CACurrentMediaTime()
                    let drawing = Task {
                        await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                            var measured = submission
                            measured.encoded = { encoded.withLock { $0 = (CACurrentMediaTime() - started) * 1000 } }
                            let frame = measured
                            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
                        }
                    }
                    release.signal()
                    let accepted = try await preparing.value
                    let prepared = (CACurrentMediaTime() - started) * 1000
                    let error = await drawing.value
                    XCTAssertNil(error)
                    XCTAssertNotNil(accepted)
                    let actual = try await Self.image(renderer, submission)
                    XCTAssertEqual(actual, expected)
                    if cycle > 0 {
                        var usage = rusage()
                        getrusage(RUSAGE_SELF, &usage)
                        results.append([
                            "quads": count, "bytes": large.byteCount, "encode_ready_ms": encoded.withLock { $0 },
                            "replacement_ready_ms": prepared, "peak_rss_bytes": usage.ru_maxrss,
                        ])
                    }
                }
                await renderer.finish()
            }
            let data = try JSONSerialization.data(
                withJSONObject: [
                    "scope": "Offscreen frame availability during copies of an identical retained packet; not live FPS",
                    "pid": getpid(), "thermal_state": ProcessInfo.processInfo.thermalState.rawValue, "samples": results,
                ], options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: output))
        #endif
    }

    private func fixture(byteLimit: Int = 768 << 20) throws -> (MetalRenderer, GeometryAllocationGate, any MTLTexture) {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let allocator = GeometryAllocationGate(device)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, byteLimit: byteLimit, geometryAllocator: allocator.make)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 32, height: 32, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return (renderer, allocator, try XCTUnwrap(device.makeTexture(descriptor: descriptor)))
    }

    private func packet(_ address: ColumnAddress, count: Int = 1) -> TerrainPacket {
        TerrainPacket(
            address: address,
            opaque: Array(repeating: TerrainQuad(position: RenderPackPosition(8, 8, 8), surface: UInt32(4 << 16), tint: 0xffffff, shape: 0), count: count),
            translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
    }

    private func frame(_ texture: any MTLTexture) -> DrawableFrame {
        DrawableFrame(texture: texture, camera: CameraSnapshot(position: SIMD3(8.5, 8.5, -4), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil))
    }

    private static func image(_ renderer: MetalRenderer, _ frame: DrawableFrame) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        XCTAssertNil(error)
        var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
        frame.texture.getBytes(&pixels, bytesPerRow: 32 * 4, from: MTLRegionMake2D(0, 0, 32, 32), mipmapLevel: 0)
        return pixels
    }
}

private final class GeometryAllocationGate: Sendable {
    private let device: any MTLDevice
    private let action = Mutex<(@Sendable () -> Bool)?>(nil)
    private let copied = Mutex(0)
    var copiedBytes: Int { copied.withLock { $0 } }

    init(_ device: any MTLDevice) { self.device = device }

    func next(_ value: @escaping @Sendable () -> Bool) { action.withLock { $0 = value } }

    func hold(_ entered: XCTestExpectation) -> DispatchSemaphore {
        let release = DispatchSemaphore(value: 0)
        next {
            entered.fulfill()
            release.wait()
            return true
        }
        return release
    }

    func make(_ data: UnsafeRawBufferPointer) -> (any MTLBuffer)? {
        let pending = action.withLock { value in
            let result = value
            value = nil
            return result
        }
        guard pending?() != false else { return nil }
        copied.withLock { $0 += data.count }
        return device.makeBuffer(bytes: data.baseAddress!, length: data.count, options: .storageModeShared)
    }
}
