import Analysis
import Assets
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class FoxAppearanceRenderingTests: XCTestCase {
    func testRedAndSnowAdultAndBabySleepFramesAreDeterministicAndDistinct() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let size = 256
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var frames: [String: [UInt8]] = [:]
        for type in ["red", "snow"] {
            for age in [0, -24000] {
                for sleeping in [false, true] {
                    let data: NBT = .compound([
                        "id": .string("minecraft:fox"), "UUID": .ints([1, 2, 3, 4]), "Type": .string(type),
                        "Age": .int(Int32(age)), "Sleeping": .byte(sleeping ? 1 : 0),
                        "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                    ])
                    let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
                    let model = try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials)
                    let ready = try await renderer.prepareModel(model)
                    let direction = sleeping ? SIMD3<Float>(-1, 0.3, 0.7) : SIMD3<Float>(0.7, 0.3, -1)
                    let frame = ModelFrame(
                        texture: texture, eye: model.center + simd_normalize(direction) * model.radius * 3,
                        center: model.center, aspect: 1, animatedTextures: false, animatedEntities: false, time: 0)
                    func pixels() async -> [UInt8] {
                        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                            Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
                        }
                        var bytes = [UInt8](repeating: 0, count: size * size * 4)
                        texture.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
                        return bytes
                    }
                    let bytes = await pixels()
                    let repeated = await pixels()
                    let background = Array(bytes[0..<4])
                    XCTAssertEqual(bytes, repeated)
                    XCTAssertGreaterThan(stride(from: 0, to: bytes.count, by: 4).filter { Array(bytes[$0..<$0 + 4]) != background }.count, 500)
                    let suffix = "-age\(age)-\(sleeping ? "sleep" : "awake")"
                    let name = type + suffix
                    if sleeping { XCTAssertNotEqual(bytes, frames[type + "-age\(age)-awake"]) }
                    if type == "snow" { XCTAssertNotEqual(bytes, frames["red" + suffix]) }
                    frames[name] = bytes
                    if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                        var rgba = bytes
                        for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
                        try ExportImages.png(rgba, width: size, height: size).write(
                            to: URL(fileURLWithPath: folder).appendingPathComponent("fox-" + name + ".png"))
                    }
                    XCTAssertEqual(entity.data, data)
                }
            }
        }
        await renderer.finish()
    }
}
