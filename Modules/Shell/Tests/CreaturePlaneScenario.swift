import Assets
import MapsCore
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class CreaturePlaneScenario {
    let renderer: MetalRenderer
    private let materials: MaterialLibrary
    private let mesh: SurfaceMesh
    private let texture: any MTLTexture

    init(materials: MaterialLibrary) throws {
        self.materials = materials
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let node: NBT = .compound(["id": .string("minecraft:bat"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)])])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
        mesh = try SurfaceMesh.build(entity: entity, materials: materials)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 192, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    func verify() async throws {
        for direction in [SIMD3<Float>(0.8, 0.4, 1), SIMD3(-0.8, 0.4, -1)] {
            let original = try await render(mesh, direction: direction)
            let reversed = try await render(SurfaceMesh(faces: Array(mesh.faces.reversed()), limitations: mesh.limitations), direction: direction)
            XCTAssertEqual(original, reversed)
            let background = Array(original.prefix(4))
            XCTAssertGreaterThan(stride(from: 0, to: original.count, by: 4).filter { Array(original[$0..<$0 + 4]) != background }.count, 200)
        }
    }

    private func render(_ mesh: SurfaceMesh, direction: SIMD3<Float>) async throws -> [UInt8] {
        let model = try SelectionModel.build(mesh, materials: materials)
        let ready = try await renderer.prepareModel(model)
        let frame = ModelFrame(
            texture: texture, eye: model.center + simd_normalize(direction) * model.radius * 3.5,
            center: model.center, aspect: 1.5, animatedTextures: false)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
        }
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return pixels
    }
}
