import Analysis
import Assets
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class ShulkerPoseRenderingTests: XCTestCase {
    func testOpeningAndSixAttachmentsHaveDistinctDeterministicOffscreenFrames() async throws {
        let fixture = try ShulkerRenderingFixture()
        var unique: [Set<Data>] = [[], []]
        for index in fixture.models.indices {
            let model = try await fixture.renderer.prepareModel(fixture.models[index])
            for view in 0..<2 {
                let image = await fixture.pixels(index: index, view: view, model: model)
                let repeated = await fixture.pixels(index: index, view: view, model: model)
                XCTAssertEqual(image, repeated)
                let background = Array(image[0..<4])
                XCTAssertGreaterThan(stride(from: 0, to: image.count, by: 4).filter { Array(image[$0..<$0 + 4]) != background }.count, 500)
                XCTAssertTrue(unique[view].insert(Data(image)).inserted, fixture.names[index])
                try fixture.save(image, index: index, view: view)
            }
        }
        XCTAssertEqual(unique.map(\.count), [11, 11])
        await fixture.renderer.finish()
    }
}

@MainActor private final class ShulkerRenderingFixture {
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
        let values = [0, 25, 50, 75, 100].map { ($0, 0) } + (0..<6).map { (65, $0) }
        names = values.map { "shulker-peek\($0.0)-face\($0.1)" }
        models = try values.map { peek, face in
            let fields: [String: NBT] = [
                "id": .string("minecraft:shulker"), "UUID": .ints([1, 2, 3, 4]),
                "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                "Peek": .byte(Int8(peek)), "AttachFace": .byte(Int8(face)),
            ]
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
            let model = try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials)
            XCTAssertEqual(model.faces, 18)
            XCTAssertTrue(model.motions.isEmpty)
            return model
        }
        let directions = [SIMD3<Float>(0.7, 0.3, -1), SIMD3<Float>(1, 0.7, 0.3)]
        let center = SIMD3<Float>(0.5, 0.5, 0.5)
        let distance = (try XCTUnwrap(models.map { simd_distance($0.center, center) + $0.radius }.max())) * 3
        let target = texture
        frames = models.map { _ in
            directions.map { direction in
                ModelFrame(
                    texture: target, eye: center + simd_normalize(direction) * distance, center: center, aspect: 1,
                    animatedTextures: false, animatedEntities: false, time: 0)
            }
        }
    }

    func pixels(index: Int, view: Int, model: RenderModel) async -> [UInt8] {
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
        try ExportImages.png(rgba, width: size, height: size).write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(names[index])-\(view).png"))
    }
}
