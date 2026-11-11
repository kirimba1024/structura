import Analysis
import Assets
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class NamedEntityPoseRenderingTests: XCTestCase {
    func testNamedPosesAndEquipmentHaveDistinctDeterministicFrames() async throws {
        let fixture = try NamedRenderingFixture()
        for pair in 0..<fixture.models.count / 2 {
            for view in 0..<2 {
                let plainModel = try await fixture.renderer.prepareModel(fixture.models[pair * 2])
                let plain = await fixture.pixels(pair * 2, view: view, model: plainModel)
                try fixture.save(plain, index: pair * 2, view: view)
                let namedModel = try await fixture.renderer.prepareModel(fixture.models[pair * 2 + 1])
                let named = await fixture.pixels(pair * 2 + 1, view: view, model: namedModel)
                XCTAssertFalse(plain == named, fixture.names[pair * 2])
                let repeated = await fixture.pixels(pair * 2 + 1, view: view, model: namedModel)
                XCTAssertTrue(named == repeated, "Repeated named frame is deterministic")
                try fixture.save(named, index: pair * 2 + 1, view: view)
            }
        }
        await fixture.renderer.finish()
    }
}

@MainActor private final class NamedRenderingFixture {
    let renderer: MetalRenderer
    let texture: MTLTexture
    let models: [SelectionModel]
    let frames: [[ModelFrame]]
    let names: [String]
    let size = 256

    init() throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let equipment: [String: NBT] = [
            "HandItems": .list(type: 10, [.compound(["id": .string("minecraft:stone"), "Count": .byte(1)]), .compound([:])]),
            "ArmorItems": .list(
                type: 10, [.compound([:]), .compound([:]), .compound(["id": .string("minecraft:iron_chestplate"), "Count": .byte(1)]), .compound([:])]),
        ]
        let presets: [(String, [String: NBT])] = [
            ("cow", [:]), ("zombie", equipment), ("zombie", ["IsBaby": .byte(1)]), ("cat", ["Sitting": .byte(1)]),
            ("enderman", ["carriedBlockState": .compound(["Name": .string("minecraft:stone")])]), ("shulker", ["Peek": .byte(65), "AttachFace": .byte(4)]),
        ]
        var built: [SelectionModel] = []
        var names: [String] = []
        for (index, preset) in presets.enumerated() {
            for inverted in [false, true] {
                var fields: [String: NBT] = [
                    "id": .string("minecraft:" + preset.0), "UUID": .ints([1, 2, 3, 4]),
                    "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                    "Rotation": .list(type: 5, [.float(23), .float(preset.0 == "zombie" ? 35 : 0)]),
                    "CustomName": .string(inverted ? "{\"text\":\"Grumm\"}" : "Normal"),
                ]
                fields.merge(preset.1) { _, last in last }
                let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
                built.append(try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials))
                names.append("named-\(index)-\(preset.0)-\(inverted ? "inverted" : "plain")")
            }
        }
        models = built
        self.names = names
        let directions = [SIMD3<Float>(0.7, 0.3, -1), SIMD3<Float>(1, 0.7, 0.3)]
        let target = texture
        frames = built.indices.map { index in
            let first = built[index / 2 * 2]
            let second = built[index / 2 * 2 + 1]
            let center = (first.center + second.center) / 2
            let distance = max(simd_distance(first.center, center) + first.radius, simd_distance(second.center, center) + second.radius) * 3
            return directions.map { direction in
                ModelFrame(
                    texture: target, eye: center + simd_normalize(direction) * distance, center: center, aspect: 1,
                    animatedTextures: false, animatedEntities: false, time: 0)
            }
        }
    }

    func pixels(_ index: Int, view: Int, model: RenderModel) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task { await renderer.drawModel(frames[index][view], model: model, completion: { done.resume() }) }
        }
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        texture.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return bytes
    }

    func save(_ image: [UInt8], index: Int, view: Int) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        var rgba = image
        for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
        let directory = URL(fileURLWithPath: folder)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try ExportImages.png(rgba, width: size, height: size).write(to: directory.appendingPathComponent("\(names[index])-\(view).png"))
    }
}
