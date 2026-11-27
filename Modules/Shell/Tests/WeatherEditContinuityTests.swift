import Assets
import Document
import Formats
import Foundation
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest

final class WeatherEditContinuityTests: XCTestCase {
    func testPaintAndUndoKeepRainOverEmptyCellsWhileDryBiomesStayDry() async throws {
        let materials = try TestResources.java1211Materials()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/weather-edit-" + UUID().uuidString)) { address in
            let column = ChunkColumn(
                address: address, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.air], indices: Array(repeating: 0, count: 4096))],
                sourceBytes: 0, fingerprint: 0,
                biomes: [0: BiomePage(palette: ["minecraft:plains"], indices: Array(repeating: 0, count: 64))],
                generationStatus: "minecraft:full", motionBlocking: Array(repeating: -64, count: 256), minimumY: -64)
            return DocumentSource(column: column, digest: Data([1]))
        }
        let address = ColumnAddress(x: 0, z: 0)
        let original = try await document.column(address)
        let before = try XCTUnwrap(original)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(8, 2, 8), forward: SIMD3(0, 0, 1), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.view.animatedTextures = false
        frame.view.clouds = false
        frame.view.weatherMode = .rain
        frame.view.dayTime = 6000
        frame.dimensionID = "minecraft:overworld"
        frame.worldEnvironment = WorldEnvironment(time: 6000, raining: true, thundering: false)
        frame.time = 0.7
        do {
            _ = await renderer.retain([address], revision: 1)
            let baseline = TerrainMesher.build(before, neighbors: [:], materials: materials)
            XCTAssertEqual(baseline.weather.count, 256)
            _ = try await renderer.install(baseline)
            let wet = try await render(frame, with: renderer)
            var withoutRain = baseline
            withoutRain.weather = []
            _ = try await renderer.install(withoutRain)
            let clear = try await render(frame, with: renderer)
            XCTAssertGreaterThan(zip(wet, clear).filter { $0 != $1 }.count, 10)
            let point = BlockPosition(x: 2, y: 2, z: 2)
            _ = try await document.fill(BlockSelection(point, point), with: BlockCatalog.resolve("stone"), id: UUID())
            let painted = try await document.column(address)
            let after = try XCTUnwrap(painted)
            XCTAssertNil(after.motionBlocking)
            XCTAssertEqual(after.minimumY, -64)
            let changed = TerrainMesher.build(after, neighbors: [:], materials: materials)
            XCTAssertEqual(changed.weather.count, 256)
            XCTAssertEqual(changed.weather.first { $0.cell == 34 }?.height, 3)
            XCTAssertEqual(changed.weather.filter { $0.cell != 34 }, baseline.weather.filter { $0.cell != 34 })
            _ = try await renderer.install(changed)
            let afterPaint = try await render(frame, with: renderer)
            XCTAssertEqual(afterPaint, wet, "Painting behind the camera removed rain over unchanged empty cells")
            _ = try await document.undo(id: UUID())
            let undone = try await document.column(address)
            let restored = try XCTUnwrap(undone)
            XCTAssertEqual(restored.motionBlocking, before.motionBlocking)
            XCTAssertEqual(restored.minimumY, before.minimumY)
            let undo = TerrainMesher.build(restored, neighbors: [:], materials: materials)
            XCTAssertEqual(undo.weather, baseline.weather)
            _ = try await renderer.install(undo)
            let afterUndo = try await render(frame, with: renderer)
            XCTAssertEqual(afterUndo, wet)
            var dry = before
            dry.biomes = [0: BiomePage(palette: ["minecraft:desert"], indices: Array(repeating: 0, count: 64))]
            let desert = TerrainMesher.build(dry, neighbors: [:], materials: materials)
            XCTAssertTrue(desert.weather.isEmpty)
            _ = try await renderer.install(desert)
            let dryImage = try await render(frame, with: renderer)
            XCTAssertEqual(dryImage, clear)
            await renderer.finish()
        } catch {
            await renderer.finish()
            throw error
        }
    }

    private func render(_ frame: DrawableFrame, with renderer: MetalRenderer) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        let texture = frame.texture
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }
}
