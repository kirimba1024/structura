import Analysis
import Assets
import Formats
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class SpawnerRenderingTests: XCTestCase {
    func testNativeSpawnModelsStayVisibleWithCreaturesHiddenAndPreserveSavedData() async throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 320, height: 320, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, BlockState(name: "minecraft:spawner", properties: [:])], indices: indices)], sourceBytes: 0,
            fingerprint: 0)
        let cage = TerrainMesher.build(column, neighbors: [:], materials: materials)
        let center = SIMD3<Double>(repeating: 0.5)
        let eye = SIMD3<Double>(1.8, 1.3, 2.7)
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(center - eye)), aspect: 1, inputAt: nil)
        func render(_ packet: TerrainPacket, creatures: Bool) async throws -> [UInt8] {
            _ = try await renderer.install([packet], documentRevision: 0)
            let frame = DrawableFrame(texture: texture, camera: camera, view: ViewOptions(animatedTextures: false, showsCreatures: creatures))
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    await renderer.draw(frame) { _, error in
                        XCTAssertNil(error)
                        done.resume()
                    }
                }
            }
            var pixels = [UInt8](repeating: 0, count: 320 * 320 * 4)
            texture.getBytes(&pixels, bytesPerRow: 320 * 4, from: MTLRegionMake2D(0, 0, 320, 320), mipmapLevel: 0)
            return pixels
        }
        let empty = try await render(cage, creatures: false)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (id, baby) in [("zombie", false), ("zombie", true), ("sheep", false), ("sheep", true), ("chicken", false), ("chicken", true)] {
            var fields: [String: NBT] = ["id": .string("minecraft:" + id), "CustomName": .string("Preserved"), "Foreign": .short(-7)]
            if baby { fields[id == "zombie" ? "IsBaby" : "Age"] = id == "zombie" ? .byte(1) : .int(-100) }
            let entity = NBT.compound(fields)
            let name = id + (baby ? "-baby" : "-adult")
            let spawn: NBT = .compound(["entity": entity, "custom_spawn_rules": .compound(["Foreign": .long(9_007_199_254_740_993)])])
            let potentials: NBT = .list(type: 10, [.compound(["weight": .int(3), "data": spawn])])
            let data: NBT = .compound([
                "id": .string("minecraft:mob_spawner"), "x": .int(0), "y": .int(0), "z": .int(0), "Delay": .short(20), "SpawnData": spawn,
                "SpawnPotentials": potentials,
            ])
            var populated = column
            populated.blockEntities = [BlockEntity(position: .zero, data: data)]
            let packet = try ObjectMesher(library: models, materials: materials).attach(to: cage, column: populated)
            XCTAssertFalse(packet.objects.isEmpty, id)
            XCTAssertTrue(packet.issues.isEmpty, id)
            let hidden = try await render(packet, creatures: false)
            let visible = try await render(packet, creatures: true)
            XCTAssertEqual(hidden, visible, "The saved mob is part of the spawner, not a scene creature")
            XCTAssertGreaterThan(zip(hidden, empty).filter { $0 != $1 }.count, 100, id)
            let file = root.appendingPathComponent(name + ".nbt")
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:spawner", properties: [:])], indices: [0],
                objects: populated.blockEntities)
            try StructureFormat.write(value, to: file)
            let saved = try XCTUnwrap(StructureFormat.read(file).objects.first?.data)
            XCTAssertEqual(saved["SpawnData"], spawn)
            XCTAssertEqual(saved["SpawnPotentials"], potentials)
            XCTAssertEqual(populated.blockEntities.first?.data, data)
            let cached = try TerrainPacketCodec.decode(
                XCTUnwrap(TerrainPacketCodec.encode(packet)), address: address, layerCount: materials.textures.count,
                modelCount: materials.models?.quads.count ?? 0)
            let restored = try await render(cached, creatures: false)
            XCTAssertEqual(restored, hidden)
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                var rgba = hidden
                for index in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(index, index + 2) }
                try ExportImages.png(rgba, width: 320, height: 320).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent("spawner-" + name + ".png"))
            }
        }
        await renderer.finish()
    }
}
