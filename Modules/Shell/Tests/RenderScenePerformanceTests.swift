import Assets
import CryptoKit
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class RenderScenePerformanceTests: XCTestCase {
    private enum Scene: String, CaseIterable {
        case terrain, mixed, entities

        var objectCount: Int { self == .entities ? 256 : 0 }

        func block(x: Int, y: Int, z: Int) -> UInt16 {
            switch self {
            case .terrain:
                let surface = 12 + (x * 3 + z * 5) % 9
                return y <= surface ? (y == surface && (x / 2 + z / 2).isMultiple(of: 2) ? 5 : 1) : 0
            case .mixed:
                return switch (x % 16, z % 16, y) {
                case (_, _, 0): 1
                case (1...5, 2...5, 1...4): 2
                case (7...8, 6...13, 1...6): 3
                case (10...14, 2...13, 1...2): 4
                default: 0
                }
            case .entities:
                return y == 0 ? 1 : 0
            }
        }
    }

    func testSixOffscreenScenesKeepReadyGeometryAndControlPixels() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = try TestResources.java1211Materials()
        let archive = MinecraftClient.jar("1.21.1")
        let archiveDigest = SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe))
        for scene in Scene.allCases {
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: benchmark.mode)
            do {
                try await measure(scene, benchmark: benchmark, renderer: renderer, device: device, materials: materials, archiveDigest: Data(archiveDigest))
            } catch {
                await renderer.finish()
                throw error
            }
            await renderer.finish()
        }
    }

    private func measure(
        _ scene: Scene, benchmark: ScenarioBenchmark, renderer: MetalRenderer, device: any MTLDevice, materials: MaterialLibrary, archiveDigest: Data
    ) async throws {
        let columns = try columns(for: scene)
        let neighbors = Dictionary(uniqueKeysWithValues: columns.map { ($0.address, $0) })
        let objects = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials)
        let packets = try columns.map { column in
            let packet = TerrainMesher.build(column, neighbors: neighbors, materials: materials)
            return try objects.attach(to: packet, column: column, neighbors: neighbors)
        }
        let readyEntities = packets.flatMap(\.entityRanges)
        XCTAssertEqual(readyEntities.count, scene.objectCount)
        XCTAssertEqual(Set(readyEntities.map(\.key)).count, scene.objectCount)
        XCTAssertTrue(packets.allSatisfy { !$0.opaque.isEmpty })
        if scene == .mixed {
            let kinds = Set(packets.flatMap { $0.opaque.map { $0.surface >> RenderTerrainKindShift & 7 } })
            XCTAssertTrue(kinds.contains(BlockSurface.cutoutMipped.rawValue))
            XCTAssertTrue(kinds.contains(BlockSurface.cutout.rawValue))
            XCTAssertTrue(packets.allSatisfy { !$0.translucent.isEmpty })
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let fixture = try encoder.encode(columns) + archiveDigest
        let position = SIMD3<Double>(44, 42, -36)
        let forward = simd_normalize(SIMD3<Float>(16, 5, 16) - SIMD3<Float>(position))
        let animationTime = 8.0
        let frames = try [(256, 160), (960, 600)].map { width, height in
            let texture = try SceneCapture.texture(device: device, width: width, height: height)
            let camera = CameraSnapshot(position: position, forward: forward, aspect: Float(width) / Float(height), inputAt: nil)
            var frame = DrawableFrame(texture: texture, camera: camera, view: ViewOptions(animatedTextures: false, useWorldTime: false))
            frame.time = animationTime
            return frame
        }
        var emptyImages: [String] = []
        for frame in frames {
            try await SceneCapture.draw(frame, using: renderer)
            emptyImages.append(pixelDigest(frame.texture))
        }
        _ = await renderer.retain(Set(neighbors.keys), revision: 1)
        let installed = try await renderer.install(packets, removing: [], documentRevision: 1)
        XCTAssertEqual(installed, 1)
        let data = await renderer.report()
        let stats = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let readyColumns = try XCTUnwrap(stats["resident_columns"] as? Int)
        let objectQuads = try XCTUnwrap(stats["object_quads"] as? Int)
        XCTAssertEqual(readyColumns, columns.count)
        XCTAssertEqual(objectQuads, packets.reduce(0) { $0 + $1.objects.count })
        XCTAssertEqual(stats["pending_replacements"] as? Int, 0)
        let work = [
            "terrain_opaque_quads": packets.reduce(0) { $0 + $1.opaque.count },
            "terrain_blend_quads": packets.reduce(0) { $0 + $1.translucent.count },
            "object_quads": objectQuads,
        ]
        let draws = 16
        for (frame, emptyImage) in zip(frames, emptyImages) {
            let size = "\(frame.texture.width)x\(frame.texture.height)"
            try await SceneCapture.draw(frame, using: renderer)
            let expectedImage = pixelDigest(frame.texture)
            XCTAssertNotEqual(expectedImage, emptyImage)
            if scene == .entities {
                var terrainOnly = frame
                terrainOnly.view.showsCreatures = false
                try await SceneCapture.draw(terrainOnly, using: renderer)
                XCTAssertNotEqual(pixelDigest(frame.texture), expectedImage)
            }
            let control = ScenarioBenchmark.RenderControl(
                cameraPosition: [position.x, position.y, position.z], cameraForward: [forward.x, forward.y, forward.z], view: frame.view,
                animationTime: animationTime, readyColumns: readyColumns, readyObjects: readyEntities.count, pixelSHA256: expectedImage)
            try await benchmark.measure(
                "render-\(scene.rawValue)-\(size)", fixture: fixture, units: draws, budget: 1000, viewport: size + " offscreen", rendering: control,
                operation: {
                    for _ in 0..<draws { try await SceneCapture.draw(frame, using: renderer) }
                },
                verify: { _ in XCTAssertEqual(self.pixelDigest(frame.texture), expectedImage) }, counters: { work })
        }
    }

    private func columns(for scene: Scene) throws -> [ChunkColumn] {
        let palette: [BlockState] = [
            .air, .init(name: "minecraft:stone", properties: [:]),
            .init(name: "minecraft:oak_leaves", properties: ["distance": "1", "persistent": "true", "waterlogged": "false"]),
            .init(name: "minecraft:glass", properties: [:]), .init(name: "minecraft:water", properties: ["level": "0"]),
            .init(name: "minecraft:dirt", properties: [:]),
        ]
        return try (0..<4).map { index in
            let address = ColumnAddress(x: index % 2, z: index / 2)
            let originX = address.x * 16
            let originZ = address.z * 16
            let sections = (0..<(scene == .terrain ? 2 : 1)).map { y in
                let cells = (0..<4096).map { cell in
                    scene.block(x: originX + cell % 16, y: y * 16 + cell / 256, z: originZ + cell / 16 % 16)
                }
                return (y, SectionPage(y: y, palette: palette, indices: cells))
            }
            let nodes: [NBT] = (0..<(scene.objectCount / 4)).map { entity in
                let x = Double(originX + entity % 8 * 2) + 1
                let z = Double(originZ + entity / 8 * 2) + 1
                return .compound([
                    "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, Int32(index * 64 + entity + 1)]),
                    "Pos": .list(type: 6, [.double(x), .double(1), .double(z)]),
                    "Rotation": .list(type: 5, [.float(Float(90 * (entity % 4))), .float(0)]),
                ])
            }
            let entities = try WorldEntity.read(.list(type: 10, nodes), dataVersion: 3955, containerColumn: address)
            return ChunkColumn(
                address: address, dataVersion: 3955, sections: Dictionary(uniqueKeysWithValues: sections), sourceBytes: 0,
                fingerprint: UInt32(index + 1), entities: entities)
        }
    }

    private func pixelDigest(_ texture: any MTLTexture) -> String {
        SHA256.hash(data: Data(SceneCapture.pixels(texture))).map { String(format: "%02x", $0) }.joined()
    }
}
