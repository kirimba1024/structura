import Assets
import Formats
import Meshing
import Metal
import Rendering
import WorldFiles
import WorldModel
import XCTest

@MainActor final class SavedLightBoundaryTests: XCTestCase {
    func testReadyDarkSectionsAndEmptyNeighborColumnsKeepKnownZeroLight() throws {
        let materials = MaterialLibrary(textures: [TexturePixels(name: "end_stone", rgba: Array(repeating: 255, count: 1024))], layers: ["end_stone": 0])
        for address in [ColumnAddress(x: 0, z: 0), ColumnAddress(x: -1, z: -1)] {
            let column = try read(address, solid: true)
            var neighbors: [ColumnAddress: ChunkColumn] = [:]
            for point in address.neighbors { neighbors[point] = try read(point, solid: false) }
            let packet = TerrainMesher.build(column, neighbors: neighbors, materials: materials, merge: false)
            XCTAssertFalse(packet.opaque.isEmpty)
            XCTAssertTrue(packet.opaque.allSatisfy { $0.savedLight == 0 })
            XCTAssertFalse(packet.missingSavedLight)
            for y in [-16, -1, 0, 15, 16, 31, 32, 127] {
                XCTAssertEqual(column.savedLight(x: 8, y: y, z: 8), 0)
                XCTAssertEqual(neighbors[address.offset(1, 0)]?.savedLight(x: 0, y: y, z: 8), 0)
            }
        }
        let unavailable = try read(.init(x: 0, z: 0), solid: true, ready: false)
        XCTAssertNil(unavailable.light)
        XCTAssertNil(unavailable.savedLight(x: 8, y: 16, z: 8))
        let malformed = try read(.init(x: 0, z: 0), solid: false, malformed: true)
        XCTAssertNil(malformed.savedLight(x: 8, y: 16, z: 8))
        XCTAssertFalse(malformed.lightIssues?.isEmpty ?? true)
    }

    func testEndSavedLightHasTheSameBrightnessAtTheSectionBoundary() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "end_stone", rgba: Array(repeating: 255, count: 1024))], layers: ["end_stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 64, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let address = ColumnAddress(x: 0, z: 0)
        let column = try read(address, solid: true)
        var neighbors: [ColumnAddress: ChunkColumn] = [:]
        for point in address.neighbors { neighbors[point] = try read(point, solid: false) }
        let packet = TerrainMesher.build(column, neighbors: neighbors, materials: materials, merge: false)
        let top = try XCTUnwrap(packet.opaque.first { $0.surface >> 16 & 7 == 3 })
        var samples: [[UInt8]] = []
        for light in [top.savedLight, UInt32(0), nil] {
            _ = await renderer.retain([address], revision: 1)
            _ = try await renderer.install(
                TerrainPacket(
                    address: address, opaque: [TerrainQuad(position: 2048 << 8, surface: 3 << 16, tint: .max, shape: 0, light: light)], translucent: [],
                    minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: []))
            let camera = CameraSnapshot(position: SIMD3(0.5, 4, 0.5), forward: SIMD3(0, -1, 0.001), aspect: 1, inputAt: nil, orthographicSpan: 2)
            var frame = DrawableFrame(texture: texture, camera: camera)
            frame.dimensionID = "minecraft:the_end"
            frame.view.savedLighting = true
            frame.view.dayTime = 6000
            frame.view.clouds = false
            frame.view.distanceFog = false
            let error: String? = await withCheckedContinuation { done in
                Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
            }
            XCTAssertNil(error)
            var pixel = [UInt8](repeating: 0, count: 4)
            texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(32, 32, 1, 1), mipmapLevel: 0)
            samples.append(pixel)
        }
        XCTAssertEqual(samples[0], samples[1])
        XCTAssertLessThan(samples[0][0], samples[2][0])
        await renderer.finish()
    }

    private func read(_ address: ColumnAddress, solid: Bool, ready: Bool = true, malformed: Bool = false) throws -> ChunkColumn {
        func section(_ y: Int8, _ name: String) -> NBT {
            var fields: [String: NBT] = ["Y": .byte(y), "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string(name)])])])]
            if malformed && y == 1 { fields["BlockLight"] = .bytes(Data([0])) }
            return .compound(fields)
        }
        return try AnvilReader.column(
            .compound([
                "DataVersion": .int(3955), "xPos": .int(Int32(address.x)), "zPos": .int(Int32(address.z)), "isLightOn": .byte(ready ? 1 : 0),
                "Status": .string("minecraft:full"),
                "sections": .list(
                    type: 10, [section(0, solid ? "minecraft:end_stone" : "minecraft:air"), section(1, "minecraft:air"), section(2, "minecraft:air")]),
            ]), address: address, sourceBytes: 1, fingerprint: 0)
    }
}
