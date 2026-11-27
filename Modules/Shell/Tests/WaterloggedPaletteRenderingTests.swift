import Assets
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

final class WaterloggedPaletteRenderingTests: XCTestCase {
    func testWaterloggedChestKeepsTheSameImageWithoutAnUnusedPaletteEntry() async throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let eye = SIMD3<Double>(11, 5, 2)
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(SIMD3<Double>(8.5, 1.5, 8.5) - eye)), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.view.animatedTextures = false
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        frame.view.dayTime = 6000
        frame.dimensionID = "minecraft:overworld"
        frame.worldEnvironment = WorldEnvironment(time: 6000, raining: false, thundering: false)
        frame.time = 0
        let chest = try BlockCatalog.resolve("minecraft:chest")
        var properties = chest.properties
        properties["waterlogged"] = "true"
        let wet = BlockState(name: chest.name, properties: properties)
        properties["waterlogged"] = "false"
        let dry = BlockState(name: chest.name, properties: properties)
        do {
            _ = await renderer.retain([ColumnAddress(x: 0, z: 0)], revision: 1)
            var expected: [UInt8]?
            for variant in [1, 0, 2] {
                let column = column(wet, variant: variant)
                let terrain = TerrainMesher.build(column, neighbors: [:], materials: materials)
                XCTAssertEqual(terrain.translucent.count, 6)
                let packet = try ObjectMesher(library: models, materials: materials).attach(to: terrain, column: column)
                XCTAssertEqual(packet.objects.count, 18)
                _ = try await renderer.install(packet)
                let pixels = try await render(frame, with: renderer)
                if let expected { XCTAssertEqual(pixels, expected, "Palette variant \(variant) changed the water image") } else { expected = pixels }
            }
            let column = column(dry, variant: 0)
            let terrain = TerrainMesher.build(column, neighbors: [:], materials: materials)
            XCTAssertTrue(terrain.translucent.isEmpty)
            let packet = try ObjectMesher(library: models, materials: materials).attach(to: terrain, column: column)
            XCTAssertEqual(packet.objects.count, 18)
            _ = try await renderer.install(packet)
            let pixels = try await render(frame, with: renderer)
            let wetImage = try XCTUnwrap(expected)
            let differences = stride(from: 0, to: pixels.count, by: 4).filter { offset in
                (0..<3).contains { pixels[offset + $0] != wetImage[offset + $0] }
            }.count
            XCTAssertGreaterThan(differences, 2, "Water must contribute visible pixels around the retained chest model")
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
    }

    private func column(_ state: BlockState, variant: Int) -> ChunkColumn {
        var palette = [BlockState.air, state]
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[8 + 8 * 16 + 256] = 1
        if variant > 0 { palette.append(.init(name: "minecraft:stone", properties: [:])) }
        if variant == 2 { indices[4095] = 2 }
        return ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: palette, indices: indices)], sourceBytes: 0, fingerprint: 0)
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
