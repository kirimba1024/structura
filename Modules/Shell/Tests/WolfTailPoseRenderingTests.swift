import Analysis
import Assets
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class WolfTailPoseRenderingTests: XCTestCase {
    func testHealthAngerAndSittingHaveDeterministicFramesAtBothScales() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        var measurements: [[String: Double]] = []
        for age in [0, -24000] {
            for sitting in [false, true] {
                let states = ["wild", "injured", "healthy", "angry"]
                let entities = try states.map { try entity($0, age: age, sitting: sitting) }
                var models: [SelectionModel] = []
                for entity in entities {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
                    models.append(try SelectionModel.build(mesh, materials: materials))
                    measurements.append([
                        "age": Double(age), "sitting": sitting ? 1 : 0, "state": Double(models.count - 1), "mesh_faces": Double(mesh.faces.count),
                        "mesh_and_model_ms": Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000,
                    ])
                }
                let center = models.reduce(SIMD3<Float>.zero) { $0 + $1.center } / Float(models.count)
                let radius = try XCTUnwrap(models.map(\.radius).max())
                for scale in [1, 2] {
                    let size = 256 * scale
                    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size, height: size, mipmapped: false)
                    descriptor.storageMode = .shared
                    descriptor.usage = [.renderTarget, .shaderRead]
                    let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
                    for (view, direction) in [SIMD3<Float>(1, 0.35, 1)].enumerated() {
                        var injured: [UInt8] = []
                        for (index, model) in models.enumerated() {
                            let ready = try await renderer.prepareModel(model)
                            let frame = ModelFrame(
                                texture: texture, eye: center + simd_normalize(direction) * radius * 3, center: center, aspect: 1, animatedTextures: false,
                                animatedEntities: false, time: 0)
                            let start = DispatchTime.now().uptimeNanoseconds
                            let bytes = await pixels(renderer, model: ready, frame: frame, texture: texture, size: size)
                            measurements.append([
                                "age": Double(age), "sitting": sitting ? 1 : 0, "state": Double(index), "scale": Double(scale), "view": Double(view),
                                "ready_gpu_readback_ms": Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000,
                            ])
                            let repeated = await pixels(renderer, model: ready, frame: frame, texture: texture, size: size)
                            XCTAssertEqual(bytes, repeated)
                            let background = Array(bytes[0..<4])
                            XCTAssertGreaterThan(
                                stride(from: 0, to: bytes.count, by: 4).filter { Array(bytes[$0..<$0 + 4]) != background }.count, 500 * scale * scale)
                            if index == 1 { injured = bytes }
                            if index == 2 { XCTAssertNotEqual(bytes, injured) }
                            try save(bytes, size: size, name: "wolf-tail-age\(age)-sitting\(sitting)-\(states[index])-view\(view)-\(scale)x")
                        }
                    }
                }
            }
        }
        await renderer.finish()
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            try JSONSerialization.data(withJSONObject: measurements, options: [.prettyPrinted, .sortedKeys]).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent("wolf-tail-model-and-frame-cost.json"))
        }
    }

    func testInspectingStatesKeepsHistoryTypedNBTAndTheSourceUnchanged() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let revision = await editing.document.revision
        let history = await editing.document.history()
        for state in ["wild", "injured", "healthy", "angry"] {
            let entity = try entity(state)
            let data = entity.data
            editing.projections.showEntity(entity)
            await editing.projections.waitUntilIdle()
            XCTAssertNotNil(editing.projections.model)
            XCTAssertEqual(entity.data, data)
            XCTAssertEqual(entity.data["Foreign"], .long(73))
        }
        let after = await editing.document.revision
        let afterHistory = await editing.document.history()
        XCTAssertEqual(after, revision)
        XCTAssertEqual(afterHistory, history)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    private func entity(_ state: String, age: Int = 0, sitting: Bool = false) throws -> WorldEntity {
        let tame = state != "wild"
        let health: Float = state == "wild" ? 8 : state == "injured" ? 0 : state == "healthy" ? 40 : 20
        var data: [String: NBT] = [
            "id": .string("minecraft:wolf"), "Health": .float(health), "AngerTime": .int(state == "angry" ? 1 : 0),
            "attributes": .list(type: 10, [.compound(["id": .string("minecraft:generic.max_health"), "base": .double(tame ? 40 : 8)])]),
            "Sitting": .byte(sitting ? 1 : 0), "Age": .int(Int32(age)), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Rotation": .list(type: 5, [.float(23), .float(0)]), "Foreign": .long(73),
        ]
        if tame { data["Owner"] = .ints([5, 6, 7, 8]) }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(data)])).first)
    }

    private func pixels(_ renderer: MetalRenderer, model: RenderModel, frame: ModelFrame, texture: MTLTexture, size: Int) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task { await renderer.drawModel(frame, model: model, completion: { done.resume() }) }
        }
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        texture.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return bytes
    }

    private func save(_ bytes: [UInt8], size: Int, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        var rgba = bytes
        for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
        try ExportImages.png(rgba, width: size, height: size).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
