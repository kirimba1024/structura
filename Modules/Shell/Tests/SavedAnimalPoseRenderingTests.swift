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

@MainActor final class SavedAnimalPoseRenderingTests: XCTestCase {
    func testSavedAnimalPosesHaveDistinctDeterministicOffscreenFrames() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let size = 256
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let directions = [SIMD3<Float>(0.7, 0.3, -1), SIMD3<Float>(1, 0.2, 0.1)]
        for kind in ["cat", "parrot", "fox", "bat", "enderman"] {
            for age in kind == "cat" || kind == "fox" ? [0, -24000] : [0] {
                let flags =
                    kind == "enderman"
                    ? ["", "carriedBlockState"]
                    : kind == "bat" ? ["", "BatFlags"] : kind == "fox" ? ["", "Sitting", "Sleeping", "Crouching"] : ["", "Sitting"]
                let models = try flags.map {
                    try SelectionModel.build(SurfaceMesh.build(entity: entity(kind, flag: $0, age: age), materials: materials), materials: materials)
                }
                let center = models.reduce(SIMD3<Float>.zero) { $0 + $1.center } / Float(models.count)
                let radius = try XCTUnwrap(models.map(\.radius).max())
                var baseline: [[UInt8]] = []
                for (index, model) in models.enumerated() {
                    let ready = try await renderer.prepareModel(model)
                    for (view, direction) in directions.enumerated() {
                        let frame = ModelFrame(
                            texture: texture, eye: center + simd_normalize(direction) * radius * 3, center: center, aspect: 1,
                            animatedTextures: false, animatedEntities: false, time: 0)
                        func pixels() async -> [UInt8] {
                            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                                Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
                            }
                            var bytes = [UInt8](repeating: 0, count: size * size * 4)
                            texture.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
                            return bytes
                        }
                        let image = await pixels()
                        let repeated = await pixels()
                        let background = Array(image[0..<4])
                        XCTAssertEqual(image, repeated)
                        XCTAssertGreaterThan(stride(from: 0, to: image.count, by: 4).filter { Array(image[$0..<$0 + 4]) != background }.count, 500)
                        if index == 0 { baseline.append(image) } else { XCTAssertNotEqual(image, baseline[view]) }
                        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                            var rgba = image
                            for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
                            let name = "\(kind)-age\(age)-\(flags[index].isEmpty ? "standing" : flags[index].lowercased())-\(view).png"
                            try ExportImages.png(rgba, width: size, height: size).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
                        }
                    }
                }
            }
        }
        await renderer.finish()
    }

    func testViewingSavedPosesDoesNotChangeTheDocumentHistoryNBTOrSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let revision = editing.documentRevision
        let history = editing.statusModel.history
        for (kind, flag) in [
            ("cat", "Sitting"), ("parrot", "Sitting"), ("fox", "Sitting"), ("fox", "Sleeping"), ("fox", "Crouching"), ("bat", "BatFlags"),
            ("enderman", "carriedBlockState"),
        ] {
            let value = try entity(kind, flag: flag, age: 0)
            let original = value.data
            editing.projections.showEntity(value)
            await editing.projections.waitUntilIdle()
            let model = try XCTUnwrap(editing.projections.model)
            XCTAssertGreaterThan(model.faces, 20)
            XCTAssertTrue(model.motions.isEmpty)
            XCTAssertEqual(value.data, original)
            XCTAssertEqual(editing.documentRevision, revision)
            XCTAssertEqual(editing.statusModel.history, history)
            XCTAssertFalse(editing.hasUnsavedChanges)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    private func entity(_ kind: String, flag: String, age: Int) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]), "Age": .int(Int32(age)),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            "Foreign": .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ]
        if !flag.isEmpty { fields[flag] = flag == "carriedBlockState" ? .compound(["Name": .string("minecraft:grass_block")]) : .byte(1) }
        if kind == "cat" { fields["Owner"] = .ints([5, 6, 7, 8]) }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
