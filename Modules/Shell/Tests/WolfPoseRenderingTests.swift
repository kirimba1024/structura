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

@MainActor final class WolfPoseRenderingTests: XCTestCase {
    func testStandingAndSittingAdultsAndBabiesHaveStableDistinctFramesFromThreeSides() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let size = 256
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let views: [(String, SIMD3<Float>)] = [("front", SIMD3(0.7, 0.3, -1)), ("side", SIMD3(1, 0.2, 0.1)), ("back", SIMD3(-0.7, 0.4, 1))]
        for age in [0, -24000] {
            let standing = try SelectionModel.build(SurfaceMesh.build(entity: wolf(sitting: false, age: age), materials: materials), materials: materials)
            let sitting = try SelectionModel.build(SurfaceMesh.build(entity: wolf(sitting: true, age: age), materials: materials), materials: materials)
            let center = (standing.center + sitting.center) / 2
            let radius = max(standing.radius, sitting.radius)
            var previous: [[UInt8]] = []
            for (state, model) in [("standing", standing), ("sitting", sitting)] {
                let ready = try await renderer.prepareModel(model)
                for (index, entry) in views.enumerated() {
                    let (name, direction) = entry
                    let frame = ModelFrame(
                        texture: texture, eye: center + simd_normalize(direction) * radius * 3, center: center, aspect: 1, animatedTextures: false,
                        animatedEntities: false, time: 0)
                    func render() async -> [UInt8] {
                        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                            Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
                        }
                        var pixels = [UInt8](repeating: 0, count: size * size * 4)
                        texture.getBytes(&pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
                        return pixels
                    }
                    let pixels = await render()
                    let repeated = await render()
                    let background = Array(pixels[0..<4])
                    XCTAssertEqual(pixels, repeated)
                    XCTAssertGreaterThan(stride(from: 0, to: pixels.count, by: 4).filter { Array(pixels[$0..<$0 + 4]) != background }.count, 1000)
                    if state == "standing" { previous.append(pixels) } else { XCTAssertNotEqual(pixels, previous[index]) }
                    if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                        var rgba = pixels
                        for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
                        try ExportImages.png(rgba, width: size, height: size).write(
                            to: URL(fileURLWithPath: folder)
                                .appendingPathComponent("wolf-age\(age)-\(state)-\(name).png"))
                    }
                }
            }
        }
        await renderer.finish()
    }

    func testViewingTheSavedPoseKeepsNBTDirtyStateHistoryAndSourceFile() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try wolf(sitting: true, age: -24000)
        let source = try Data(contentsOf: fixture.file)
        let status = editing.statusModel
        let revision = editing.documentRevision
        let history = status.history
        let original = entity.data
        editing.projections.showEntity(entity)
        await editing.projections.waitUntilIdle()
        let model = try XCTUnwrap(editing.projections.model)
        XCTAssertEqual(model.faces, 132)
        XCTAssertTrue(model.motions.isEmpty)
        XCTAssertEqual(entity.data, original)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(status.history, history)
        XCTAssertFalse(status.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    private func wolf(sitting: Bool, age: Int) throws -> WorldEntity {
        let data: NBT = .compound([
            "id": .string("minecraft:wolf"), "UUID": .ints([1, 2, 3, 4]), "Owner": .ints([5, 6, 7, 8]),
            "Sitting": .byte(sitting ? 1 : 0), "Age": .int(Int32(age)),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            "Foreign": .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ])
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
    }
}
