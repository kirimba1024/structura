import Assets
import Document
import Foundation
import Meshing
import Metal
import RenderStyle
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class TerrainRemovalContinuityTests: XCTestCase {
    func testUndoOfGrowthRemovesTheInstalledMeshAndRedoRestoresItWithoutFlight() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = terrainMaterials()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        let source = try StructureSource(value: value, file: URL(fileURLWithPath: "/in-memory/terrain-removal/source.nbt"))
        let content = DocumentContent(world: source.file, structure: source, context: TerrainRemovalContext(url: source.file))
        let coordinator = TerrainCoordinator(world: source.file, materials: materials, renderer: renderer, radius: 16, store: content.store) { _ in }
        do {
            let frame = try frame(device, at: SIMD3(16.5, 0.5, -3))
            await coordinator.update(position: SIMD3(8, 20, 8))
            try await settled(coordinator)
            let original = try await pixels(renderer, frame)
            let point = BlockPosition(x: 16, y: 0, z: 0)
            let edit = try RegionEdit(selection: BlockSelection(point, point), state: stone).expandingStructure(true)
            let placed = try await content.document.edit([edit], label: "Place outside structure", id: UUID())
            await coordinator.invalidate(placed)
            try await settled(coordinator)
            let grown = try await pixels(renderer, frame)
            XCTAssertNotEqual(grown, original)
            await coordinator.invalidate(try await content.document.undo(id: UUID()))
            try await settled(coordinator)
            let removed = try await content.document.column(point.column)
            let undone = try await pixels(renderer, frame)
            XCTAssertNil(removed)
            XCTAssertEqual(undone, original)
            await coordinator.invalidate(try await content.document.redo(id: UUID()))
            try await settled(coordinator)
            let redone = try await pixels(renderer, frame)
            XCTAssertEqual(redone, grown)
            await coordinator.invalidate(try await content.document.undo(id: UUID()))
            try await settled(coordinator)
            await coordinator.update(position: SIMD3(256, 20, 8))
            try await settled(coordinator)
            await coordinator.update(position: SIMD3(8, 20, 8))
            try await settled(coordinator)
            let returned = try await pixels(renderer, frame)
            XCTAssertEqual(returned, original)
        } catch {
            await coordinator.finish()
            await renderer.finish()
            throw error
        }
        await coordinator.finish()
        await renderer.finish()
    }

    func testReplacementAndRemovalAreAtomicAndRejectLateMeshesAndRemovals() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: terrainMaterials(), openedAt: 0, byteLimit: 1024, diagnostics: .off)
        do {
            let a = ColumnAddress(x: 0, z: 0)
            let b = a.offset(1, 0)
            let frame = try frame(device)
            _ = await renderer.retain([a, b], revision: 1)
            _ = try await renderer.install([packet(a), packet(b)], documentRevision: 1)
            let original = try await pixels(renderer, frame)
            await renderer.invalidate([a], documentRevision: 3)
            await renderer.invalidate([b], documentRevision: 4)
            let bounds = [BlockSelection(.init(x: 16, y: 0, z: 0), .init(x: 16, y: 0, z: 0))]
            await renderer.commitPreviewBounds(bounds, revision: 5, addresses: [b], erasing: true)
            let stale = try await renderer.install([packet(a, y: 1)], removing: [b], documentRevision: 3)
            XCTAssertNil(stale)
            let afterStale = try await pixels(renderer, frame)
            XCTAssertEqual(afterStale, original)
            let pending = await renderer.pendingPreviewBounds
            XCTAssertEqual(pending, bounds)
            do {
                _ = try await renderer.install([packet(a, count: 200)], removing: [b], documentRevision: 5)
                XCTFail("An oversized replacement must fail before removing any installed geometry")
            } catch is WorldError {}
            let afterFailure = try await pixels(renderer, frame)
            XCTAssertEqual(afterFailure, original)
            let failed = try await report(renderer)
            XCTAssertEqual(failed["resident_columns"] as? Int, 2)
            let accepted = try await renderer.install([packet(a, y: 1)], removing: [b], documentRevision: 5)
            XCTAssertEqual(accepted, 1)
            let current = try await pixels(renderer, frame)
            XCTAssertNotEqual(current, original)
            let completed = await renderer.pendingPreviewBounds
            XCTAssertTrue(completed.isEmpty)
            let installed = try await report(renderer)
            XCTAssertEqual(installed["resident_columns"] as? Int, 1)
            let lateMesh = try await renderer.install([packet(b)], documentRevision: 4)
            let lateRemoval = try await renderer.install([], removing: [a], documentRevision: 4)
            XCTAssertNil(lateMesh)
            XCTAssertNil(lateRemoval)
            let afterLate = try await pixels(renderer, frame)
            XCTAssertEqual(afterLate, current)
            _ = try await renderer.install([], removing: [a], documentRevision: 6)
            let empty = try await report(renderer)
            XCTAssertEqual(empty["resident_columns"] as? Int, 0)
            XCTAssertEqual(empty["gpu_geometry_bytes"] as? Int, 0)
            _ = await renderer.retain([], revision: 2)
            let retired = try await report(renderer)
            XCTAssertEqual(retired["document_revision"] as? Int, 0)
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
    }

    func testMalformedRebuildDoesNotPublishRemovalsFromTheSameBatch() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let file = world.appendingPathComponent("region/r.0.0.mca")
        var malformed = try Data(contentsOf: file)
        malformed[8197] = 255
        try malformed.write(to: file)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = terrainMaterials()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        let coordinator = TerrainCoordinator(world: world, materials: materials, renderer: renderer, radius: 16) { _ in }
        do {
            let a = ColumnAddress(x: 0, z: 0)
            let b = a.offset(1, 0)
            _ = await renderer.retain([a, b], revision: 0)
            _ = try await renderer.install([packet(a), packet(b)], documentRevision: 0)
            await coordinator.update(position: SIMD3(8, 20, 8))
            try await settled(coordinator)
            let frame = try frame(device)
            let original = try await pixels(renderer, frame)
            var view = DocumentView()
            view.revision = 1
            await coordinator.invalidate(DocumentChange(view: view, affected: [a, b], changedBlocks: 1, label: "Rebuild malformed terrain"))
            let status = try await waitForTerrain(coordinator)
            XCTAssertFalse(status.errors.isEmpty)
            let unchanged = try await pixels(renderer, frame)
            XCTAssertEqual(unchanged, original)
            let failed = try await report(renderer)
            XCTAssertEqual(failed["resident_columns"] as? Int, 2)
            XCTAssertEqual(try Data(contentsOf: file), malformed)
        } catch {
            await coordinator.finish()
            await renderer.finish()
            throw error
        }
        await coordinator.finish()
        await renderer.finish()
    }

    private func settled(_ coordinator: TerrainCoordinator) async throws {
        let status = try await waitForTerrain(coordinator)
        XCTAssertTrue(status.errors.isEmpty)
    }

    private func terrainMaterials() -> MaterialLibrary {
        MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 16 * 16 * 4))], layers: ["stone": 0])
    }

    private func packet(_ address: ColumnAddress, y: Int32 = 0, count: Int = 1) -> TerrainPacket {
        let face = TerrainQuad(position: RenderPackPosition(0, y, 0), surface: 4 << RenderTerrainFaceShift, tint: 0xffff_ffff, shape: 0)
        return TerrainPacket(
            address: address, opaque: Array(repeating: face, count: count), translucent: [], minimumY: 0, maximumY: 3, sourceFingerprint: 0,
            approximateStates: [])
    }

    private func frame(_ device: any MTLDevice, at position: SIMD3<Double> = SIMD3(0.5, 0.5, -3)) throws -> DrawableFrame {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: position, forward: .init(0, 0, 1), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.view.savedLighting = false
        frame.view.distanceFog = false
        frame.view.faceShading = false
        frame.view.ambientOcclusion = false
        frame.view.weatherMode = .clear
        frame.view.clouds = false
        frame.view.animatedTextures = false
        frame.time = 0
        return frame
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        let texture = frame.texture
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private func report(_ renderer: MetalRenderer) async throws -> [String: Any] {
        let data = await renderer.report()
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

private struct TerrainRemovalContext: DocumentContext {
    let url: URL
    let isWorld = false
    let structureVersion: Int? = 3955
    func growthInfo() throws -> DocumentGrowthInfo { DocumentGrowthInfo(version: 3955, height: .overworld) }
    func editingHeight() throws -> WorldHeight? { nil }
}
