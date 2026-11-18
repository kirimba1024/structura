import Assets
import Concurrency
import Diagnostics
import Meshing
import Metal
import Rendering
import WorldModel
import XCTest

@MainActor final class EditFrameDiagnosticsTests: XCTestCase {
    func testProfileRecordsTheDrawnPreviewAndWaitsForTheFirstMissingTerrainColumn() async throws {
        let frames = try await exercise(.profile)
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(frames[0].previewGeneration, 17)
        XCTAssertEqual(frames[0].previewHasPreparedEdit, false)
        XCTAssertEqual(frames[0].requestedDocumentRevision, 4)
        XCTAssertEqual(frames[0].installedDocumentRevision, 0)
        XCTAssertEqual(frames[0].pendingTerrainColumns, 2)
        XCTAssertNil(frames[1].previewGeneration)
        XCTAssertEqual(frames[1].acceptedPreviewRevision, 4)
        XCTAssertEqual(frames[1].pendingTerrainColumns, 2)
        XCTAssertEqual(frames[2].installedDocumentRevision, 4)
        XCTAssertEqual(frames[2].pendingTerrainColumns, 0)
        XCTAssertNil(frames[2].acceptedPreviewRevision)
        XCTAssertTrue(frames.allSatisfy { $0.timing?.presentedAt == nil })
    }

    func testNormalFramesDoNotCollectTheProfileOnlyTerrainState() async throws {
        let frames = try await exercise(.normal)
        XCTAssertEqual(frames.count, 3)
        XCTAssertTrue(
            frames.allSatisfy {
                $0.requestedDocumentRevision == nil && $0.installedDocumentRevision == nil && $0.pendingTerrainColumns == nil
                    && $0.previewGeneration == nil && $0.previewHasPreparedEdit == nil && $0.acceptedPreviewRevision == nil
            })
    }

    private func exercise(_ mode: DiagnosticMode) async throws -> [RuntimeFrame] {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [.init(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: mode)
        do {
            let a = ColumnAddress(x: 0, z: 0)
            let b = ColumnAddress(x: 1, z: 0)
            _ = await renderer.retain([a, b], revision: 1)
            func packet(_ address: ColumnAddress) -> TerrainPacket {
                TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
            }
            _ = try await renderer.install([packet(a)], documentRevision: 0)
            let value = BlockClipboard(
                dataVersion: 3955, size: .init(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
            let prepared = try await renderer.preparePreview(PreviewGeometry.placement(value, at: .zero, materials: materials))
            let preview = try XCTUnwrap(prepared)
            await renderer.invalidate([a, b], documentRevision: 4)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 64, mipmapped: false)
            descriptor.usage = [.renderTarget]
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let camera = CameraSnapshot(position: .init(4, 4, 4), forward: .init(-0.57735, -0.57735, -0.57735), aspect: 1, inputAt: nil)
            var frame = DrawableFrame(texture: texture, camera: camera, preview: preview)
            frame.requestedDocumentRevision = 4
            frame.previewGeneration = 17
            frame.view.clouds = false
            frame.view.weatherMode = .clear
            frame.view.animatedTextures = false
            try await draw(frame, renderer: renderer)
            await renderer.commitPreview(preview, revision: 4, addresses: [a, b])
            frame.preview = nil
            try await draw(frame, renderer: renderer)
            _ = try await renderer.install([packet(a), packet(b)], documentRevision: 4)
            try await draw(frame, renderer: renderer)
            let frames = await renderer.recordedFrames(since: 0)
            await renderer.finish()
            return frames.sorted { ($0.id ?? 0) < ($1.id ?? 0) }
        } catch {
            await renderer.finish()
            throw error
        }
    }

    private func draw(_ frame: DrawableFrame, renderer: MetalRenderer) async throws {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
    }
}
