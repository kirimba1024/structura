import Assets
import Meshing
import Metal
import RenderStyle
import Rendering
import Synchronization
import WorldModel
import XCTest

@MainActor final class PreviewAllocationFailureTests: XCTestCase {
    func testFailedMaskOpaqueAndBlendUploadsReleasePartialBuffersAndKeepThePreviousPreviewUsable() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let probe = PreviewAllocationProbe(device: device)
        let fixture = try await HandoffRenderFixture(geometryAllocator: probe.allocate)
        do {
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
            let opaque = try PreviewGeometry.placement(value, at: .zero, materials: fixture.materials)
            let blended = opaque.vertices.map { vertex in
                let flags = (UInt32(vertex.position.w) & ~UInt32(RenderSurfaceOpaque)) | UInt32(RenderSurfaceBlend)
                return PreviewVertex(
                    position: SIMD4(vertex.position.x + 2, vertex.position.y, vertex.position.z, Float(flags)), texture: vertex.texture,
                    color: SIMD4(vertex.color.x, vertex.color.y, vertex.color.z, 0.5))
            }
            let geometry = PreviewGeometry(
                vertices: opaque.vertices + blended, origin: .zero, changedCells: 2, replacedBlocks: [.zero, .init(x: 2, y: 0, z: 0)])
            let prepared = try await fixture.renderer.prepareEditorPreview(geometry)
            let previous = try XCTUnwrap(prepared)
            let previousRender = try XCTUnwrap(fixture.renderer.resolvePreview(previous))
            let expected = await fixture.pixels(preview: previousRender)
            let baseline = probe.liveBuffers
            for failure in 1...3 {
                probe.fail(at: failure)
                do {
                    _ = try await fixture.renderer.prepareEditorPreview(geometry)
                    XCTFail("Allocation failure published a Preview")
                } catch {
                    XCTAssertTrue(error.localizedDescription.contains("allocation failed"), error.localizedDescription)
                }
                XCTAssertEqual(probe.attempts, failure)
                XCTAssertEqual(probe.liveBuffers, baseline)
                let current = try XCTUnwrap(fixture.renderer.resolvePreview(previous))
                let actual = await fixture.pixels(preview: current)
                XCTAssertEqual(actual, expected)
            }
            probe.fail(at: nil)
            let retry = try await fixture.renderer.prepareEditorPreview(geometry)
            let retried = try XCTUnwrap(retry)
            let rendered = try XCTUnwrap(fixture.renderer.resolvePreview(retried))
            let actual = await fixture.pixels(preview: rendered)
            XCTAssertEqual(actual, expected)
            XCTAssertEqual(probe.attempts, 3)
            var distant = geometry
            distant.faceOrigins = Array(repeating: .init(32, 0, 0, 0), count: distant.vertices.count / 6)
            let beforeOriginUpload = probe.liveBuffers
            probe.fail(at: 4)
            do {
                _ = try await fixture.renderer.prepareEditorPreview(distant)
                XCTFail("Failed origin allocation published a Preview")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("allocation failed"), error.localizedDescription)
            }
            XCTAssertEqual(probe.attempts, 4)
            XCTAssertEqual(probe.liveBuffers, beforeOriginUpload)
            probe.fail(at: nil)
            await fixture.renderer.finish()
        } catch {
            await fixture.renderer.finish()
            throw error
        }
    }

    func testFailedSecondTerrainUploadKeepsBothOldColumnsAndAcceptedPreviewUntilRetry() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let probe = PreviewAllocationProbe(device: device)
        let fixture = try await HandoffRenderFixture(focus: SIMD3(8, 0.5, 0.5), geometryAllocator: probe.allocate)
        do {
            let a = ColumnAddress(x: 0, z: 0)
            let b = ColumnAddress(x: 1, z: 0)
            _ = await fixture.renderer.retain([a, b], revision: 2)
            _ = try await fixture.renderer.install(
                [fixture.packet([.zero], address: a), fixture.packet([.init(x: 16, y: 0, z: 0)], address: b)], documentRevision: 0)
            let preview = fixture.body.placed(at: .init(x: 4, y: 0, z: 0))
            await fixture.renderer.invalidate([a, b], documentRevision: 1)
            await fixture.renderer.commitPreview(preview, revision: 1, addresses: [a, b])
            let expected = await fixture.pixels()
            let bounds = await fixture.renderer.pendingPreviewBounds
            XCTAssertFalse(bounds.isEmpty)
            let baseline = probe.liveBuffers
            let packets = [fixture.packet([.init(x: 2, y: 0, z: 0)], address: a), fixture.packet([.init(x: 18, y: 0, z: 0)], address: b)]
            probe.fail(at: 2)
            do {
                _ = try await fixture.renderer.install(packets, documentRevision: 1)
                XCTFail("Allocation failure accepted partially replaced terrain")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("allocation failed"), error.localizedDescription)
            }
            XCTAssertEqual(probe.attempts, 2)
            XCTAssertEqual(probe.liveBuffers, baseline)
            let actual = await fixture.pixels()
            XCTAssertEqual(actual, expected)
            let pending = await fixture.renderer.pendingPreviewBounds
            XCTAssertEqual(pending, bounds)
            probe.fail(at: nil)
            let installed = try await fixture.renderer.install(packets, documentRevision: 1)
            XCTAssertNotNil(installed)
            let ready = await fixture.renderer.pendingPreviewBounds
            XCTAssertTrue(ready.isEmpty)
            let updated = await fixture.pixels()
            XCTAssertGreaterThan(fixture.difference(updated, expected), 8)
            XCTAssertEqual(probe.liveBuffers, baseline)
            await fixture.renderer.finish()
        } catch {
            await fixture.renderer.finish()
            throw error
        }
    }
}

private final class PreviewAllocationProbe: Sendable {
    private struct Reference: @unchecked Sendable { weak var buffer: (any MTLBuffer)? }
    private struct State {
        var attempts = 0
        var failure: Int?
        var references: [Reference] = []
    }
    private let state = Mutex(State())
    private let device: any MTLDevice

    init(device: any MTLDevice) { self.device = device }

    func fail(at allocation: Int?) {
        state.withLock {
            $0.attempts = 0
            $0.failure = allocation
        }
    }

    func allocate(_ bytes: UnsafeRawBufferPointer) -> (any MTLBuffer)? {
        let failed = state.withLock {
            $0.attempts += 1
            return $0.attempts == $0.failure
        }
        guard !failed else { return nil }
        guard let buffer = device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared) else { return nil }
        state.withLock {
            $0.references.removeAll { $0.buffer == nil }
            $0.references.append(Reference(buffer: buffer))
        }
        return buffer
    }

    var attempts: Int { state.withLock { $0.attempts } }
    var liveBuffers: Int { state.withLock { $0.references.filter { $0.buffer != nil }.count } }
}
