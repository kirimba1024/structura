import Analysis
import Assets
import Foundation
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class EndCrystalRenderingTests: XCTestCase {
    func testBothBaseStatesAreStableInCardsAndScenesFromFiveViewsAtBothScales() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let views: [(String, SIMD3<Float>)] = [
            ("front", .init(0.7, 0.4, -1)), ("side", .init(1, 0.2, 0.1)),
            ("back", .init(-0.7, 0.5, 1)), ("below", .init(0.3, -1, 0.2)), ("grazing", .init(1, 0.02, -0.01)),
        ]
        var results: [[String: Any]] = []
        for showBottom in [false, true] {
            let started = ProcessInfo.processInfo.systemUptime
            let packet = try packet(materials, showBottom: showBottom)
            let mesh = try SurfaceMesh.build(entity: entity(showBottom), materials: materials)
            let model = try SelectionModel.build(mesh, materials: materials)
            let reversed = try SelectionModel.build(SurfaceMesh(faces: Array(mesh.faces.reversed()), limitations: []), materials: materials)
            let preparation = (ProcessInfo.processInfo.systemUptime - started) * 1000
            var reordered = packet
            reordered.objects.reverse()
            let scene = try await renderer.prepareIsolation([packet])
            let sceneReversed = try await renderer.prepareIsolation([reordered])
            for scale in [1, 2] {
                let target = try texture(device, width: 320 * scale, height: 240 * scale)
                for (name, direction) in views {
                    let eye = model.center + simd_normalize(direction) * model.radius * 3
                    let frame = ModelFrame(
                        texture: target, eye: eye, center: model.center, aspect: 4 / 3, animatedTextures: false, animatedEntities: false, time: 0)
                    let ready = try await renderer.prepareModel(model)
                    let start = ProcessInfo.processInfo.systemUptime
                    let card = await pixels(renderer, frame: frame, model: ready)
                    let cardMS = (ProcessInfo.processInfo.systemUptime - start) * 1000
                    let reversedModel = try await renderer.prepareModel(reversed)
                    let cardReversed = await pixels(renderer, frame: frame, model: reversedModel)
                    let cardChanged = changedPixels(card, cardReversed)
                    XCTAssertLessThanOrEqual(cardChanged, 4 * scale * scale, "card / \(showBottom) / \(name)")
                    let background = Array(card.prefix(4))
                    XCTAssertGreaterThan(stride(from: 0, to: card.count, by: 4).filter { Array(card[$0..<$0 + 4]) != background }.count, 500 * scale * scale)
                    let origin = SIMD3<Double>(8, 64, 8)
                    let camera = CameraSnapshot(position: origin + SIMD3<Double>(eye), forward: simd_normalize(model.center - eye), aspect: 4 / 3, inputAt: nil)
                    var world = DrawableFrame(texture: target, camera: camera)
                    world.isolation = BlockSelection(.init(x: 6, y: 62, z: 6), .init(x: 10, y: 67, z: 10))
                    world.isolatedTerrain = scene
                    world.time = 0
                    world.view.savedLighting = false
                    world.view.distanceFog = false
                    world.view.animatedTextures = false
                    let worldStart = ProcessInfo.processInfo.systemUptime
                    let image = await pixels(renderer, scene: world)
                    let worldMS = (ProcessInfo.processInfo.systemUptime - worldStart) * 1000
                    world.isolatedTerrain = sceneReversed
                    let worldReversed = await pixels(renderer, scene: world)
                    let worldChanged = changedPixels(image, worldReversed)
                    XCTAssertLessThanOrEqual(worldChanged, 4 * scale * scale, "world / \(showBottom) / \(name)")
                    results.append([
                        "base": showBottom, "view": name, "scale": scale, "faces": mesh.faces.count, "packet_bytes": packet.byteCount,
                        "mesh_and_model_ms": preparation, "card_with_readback_ms": cardMS, "world_with_readback_ms": worldMS,
                        "card_order_changed_pixels": cardChanged, "world_order_changed_pixels": worldChanged,
                    ])
                    if scale == 1 {
                        try save(card, target: target, name: "crystal-card-base\(showBottom)-\(name)")
                        try save(image, target: target, name: "crystal-world-base\(showBottom)-\(name)")
                    }
                }
            }
        }
        await renderer.finish()
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let report: [String: Any] = [
                "scope": "Static editor phase 0; 320x240 and 640x480 offscreen card/world; descriptive timings include readback", "frames": results,
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("end-crystal-frames.json"))
        }
    }

    func testHalfAlphaControlTexelRemainsOpaqueInTheCardAndWorldCutoutPasses() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try texture(device, width: 320, height: 240)
        let atlas = try XCTUnwrap(materials.objects?.atlas)
        let tile = try XCTUnwrap(atlas.tiles["entity/end_crystal/end_crystal"])
        let uv = (tile.origin + SIMD2<Float>(96.5, 56.5)) / SIMD2(Float(atlas.width), Float(atlas.height))
        let sample = (Int(tile.origin.x) + 96 + (Int(tile.origin.y) + 56) * atlas.width) * 4
        XCTAssertEqual(atlas.pixels[sample + 3], 127)
        let quad = ObjectQuad(
            points: [.init(7.5, 64.4, 8), .init(8.5, 64.4, 8), .init(8.5, 65.4, 8), .init(7.5, 65.4, 8)],
            uv: Array(repeating: uv, count: 4), lowAlphaCutoff: true
        ).creature()
        let mesh = SurfaceMesh(faces: [SurfaceMesh.unpack(quad, offset: .init(-8, -64, -8))], limitations: [])
        let model = try SelectionModel.build(mesh, materials: materials)
        let incorrect = SurfaceMesh(
            faces: mesh.faces.map { face in
                var face = face
                face.lowAlphaCutoff = false
                return face
            }, limitations: [])
        let ready = try await renderer.prepareModel(model)
        let frame = ModelFrame(texture: target, eye: model.center + SIMD3(0, 0, -4), center: model.center, aspect: 4 / 3, animatedTextures: false, time: 0)
        let correct = await pixels(renderer, frame: frame, model: ready)
        let incorrectModel = try await renderer.prepareModel(SelectionModel.build(incorrect, materials: materials))
        let dropped = await pixels(renderer, frame: frame, model: incorrectModel)
        XCTAssertGreaterThan(changedPixels(correct, dropped), 100)
        var packet = TerrainPacket(
            address: .init(x: 0, z: 0), opaque: [], translucent: [], minimumY: 62, maximumY: 68,
            sourceFingerprint: 0, approximateStates: [], objects: [quad])
        let native = try await renderer.prepareIsolation([packet])
        packet.objects = packet.objects.map { quad in
            ObjectQuad(
                points: quad.points.map { SIMD3($0.x, $0.y, $0.z) }, uv: [quad.geometry.uv0, quad.geometry.uv1, quad.geometry.uv2, quad.geometry.uv3],
                tint: quad.material.x
            ).creature()
        }
        let highCutoff = try await renderer.prepareIsolation([packet])
        let camera = CameraSnapshot(position: .init(8, 64.9, 4), forward: .init(0, 0, 1), aspect: 4 / 3, inputAt: nil)
        var world = DrawableFrame(texture: target, camera: camera)
        world.isolation = BlockSelection(.init(x: 6, y: 62, z: 6), .init(x: 10, y: 67, z: 10))
        world.isolatedTerrain = native
        world.time = 0
        world.view.savedLighting = false
        world.view.distanceFog = false
        let visible = await pixels(renderer, scene: world)
        world.isolatedTerrain = highCutoff
        let missing = await pixels(renderer, scene: world)
        XCTAssertGreaterThan(changedPixels(visible, missing), 100)
        await renderer.finish()
    }

    private func entity(_ base: Bool) throws -> WorldEntity {
        let data: NBT = .compound([
            "id": .string("minecraft:end_crystal"), "ShowBottom": .byte(base ? 1 : 0),
            "Pos": .list(type: 6, [.double(8), .double(64), .double(8)]),
        ])
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
    }

    private func packet(_ materials: MaterialLibrary, showBottom: Bool) throws -> TerrainPacket {
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [try entity(showBottom)])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 62, maximumY: 68, sourceFingerprint: 0, approximateStates: [])
        return try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column)
    }

    private func texture(_ device: any MTLDevice, width: Int, height: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func pixels(_ renderer: MetalRenderer, frame: ModelFrame, model: RenderModel) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task { await renderer.drawModel(frame, model: model, onFailure: { XCTFail($0) }) { done.resume() } }
        }
        return read(frame.texture)
    }

    private func pixels(_ renderer: MetalRenderer, scene: DrawableFrame) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(scene) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        return read(scene.texture)
    }

    private func read(_ texture: any MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private func changedPixels(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).filter { offset in (0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } }.count
    }

    private func save(_ bytes: [UInt8], target: any MTLTexture, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        var rgba = bytes
        for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
        try ExportImages.png(rgba, width: target.width, height: target.height).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
