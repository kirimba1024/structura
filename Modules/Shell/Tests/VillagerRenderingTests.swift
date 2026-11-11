import Analysis
import Assets
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class VillagerRenderingTests: XCTestCase {
    private typealias Look = (kind: String, biome: String, profession: String, level: Int, baby: Bool)

    func testClothingAndPackOverridesRemainVisibleOnTheGPU() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let kinds = ["villager", "zombie_villager"]
        let looks: [Look] = kinds.flatMap { kind in
            ["plains", "taiga", "savanna"].flatMap { biome in
                ["none", "nitwit", "farmer"].map { (kind, biome, $0, 5, false) }
            } + [(kind, "plains", "farmer", 1, false), (kind, "taiga", "farmer", 5, true)]
        }
        let baseline = try await render(looks, materials: materials, device: device, name: "vanilla")
        for kind in kinds {
            XCTAssertNotEqual(baseline[kind + "-plains-none-l5"], baseline[kind + "-taiga-none-l5"])
            XCTAssertNotEqual(baseline[kind + "-plains-none-l5"], baseline[kind + "-savanna-none-l5"])
            XCTAssertNotEqual(baseline[kind + "-taiga-none-l5"], baseline[kind + "-taiga-farmer-l5"])
            XCTAssertNotEqual(baseline[kind + "-plains-farmer-l1"], baseline[kind + "-plains-farmer-l5"])
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pack = root.appendingPathComponent("villager.zip")
        let magenta = try ExportImages.png(Array(repeating: [UInt8(255), 0, 255, 255], count: 64 * 64).flatMap { $0 }, width: 64, height: 64)
        let files = kinds.flatMap { kind in
            [
                ("assets/minecraft/textures/entity/" + kind + "/type/taiga.png", magenta),
                ("assets/minecraft/textures/entity/" + kind + "/profession/farmer.png.mcmeta", Data(#"{"villager":{"hat":"none"}}"#.utf8)),
            ]
        }
        try TestResources.archive(files).data.write(to: pack)
        let before = try Data(contentsOf: pack)
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let overridden = try MaterialLibrary.load(from: jar, packs: [pack])
        let packed = try await render(kinds.map { ($0, "taiga", "farmer", 5, false) }, materials: overridden, device: device, name: "pack")
        for kind in kinds {
            let key = kind + "-taiga-farmer-l5"
            let pixels = try XCTUnwrap(packed[key])
            XCTAssertNotEqual(baseline[key], pixels)
            XCTAssertGreaterThan(stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 100 && pixels[$0 + 1] < 40 && pixels[$0 + 2] > 100 }.count, 100)
        }
        XCTAssertEqual(try Data(contentsOf: pack), before)
    }

    private func render(_ looks: [Look], materials: MaterialLibrary, device: any MTLDevice, name: String) async throws -> [String: [UInt8]] {
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 320, height: 240, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var results: [String: [UInt8]] = [:]
        for look in looks {
            let node: NBT = .compound([
                "id": .string("minecraft:" + look.kind), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                "Age": .int(look.baby ? -24000 : 0), "IsBaby": .byte(look.baby ? 1 : 0),
                "VillagerData": .compound([
                    "type": .string("minecraft:" + look.biome), "profession": .string("minecraft:" + look.profession), "level": .int(Int32(look.level)),
                ]),
            ])
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            let model = try SelectionModel.build(mesh, materials: materials)
            let ready = try await renderer.prepareModel(model)
            let frame = ModelFrame(
                texture: texture, eye: model.center + simd_normalize(SIMD3<Float>(0.65, 0.25, -1)) * model.radius * 3,
                center: model.center, aspect: 4 / 3, animatedTextures: false)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
            }
            var pixels = [UInt8](repeating: 0, count: 320 * 240 * 4)
            texture.getBytes(&pixels, bytesPerRow: 320 * 4, from: MTLRegionMake2D(0, 0, 320, 240), mipmapLevel: 0)
            let key = "\(look.kind)-\(look.biome)-\(look.profession)-l\(look.level)" + (look.baby ? "-baby" : "")
            results[key] = pixels
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
                try ExportImages.png(pixels, width: 320, height: 240).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent(name + "-" + key + ".png"))
            }
            XCTAssertEqual(entity.data, node)
        }
        await renderer.finish()
        return results
    }
}
