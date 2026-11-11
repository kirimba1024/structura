import Assets
import MapsCore
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class FluidRenderingTests: XCTestCase {
    func testFluidCostOnTheFullWorldRadiusWithoutAWindow() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_FLUID_WORLD"] else {
            throw XCTSkip("Set STRUCTURA_FLUID_WORLD to run this optional fixture scenario")
        }
        let world = URL(fileURLWithPath: path)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = try TestResources.materials()
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let products = TerrainProducts(world: world, materials: materials)
        let position = SIMD3<Double>(-1307.7, 58.1, 501.1)
        let addresses = TerrainCoordinator.addresses(around: position, radius: TerrainRange.blocks)
        _ = await renderer.retain(Set(addresses), revision: 1)
        try await withThrowingTaskGroup(of: PreparedTerrain?.self) { group in
            var next = 0
            func enqueue() {
                guard next < addresses.count else { return }
                let address = addresses[next]
                next += 1
                group.addTask { try await products.prepare(address) }
            }
            for _ in 0..<4 { enqueue() }
            while let prepared = try await group.next() {
                if let prepared { _ = try await renderer.install(prepared.packet) }
                enqueue()
            }
        }
        let point = BlockPosition(x: Int(floor(position.x)), y: Int(floor(position.y)), z: Int(floor(position.z)))
        let column = try XCTUnwrap(AnvilReader(world: world).read(point.column))
        let immersion = FluidImmersion.sample(point, column: column, colors: materials.biomes)
        XCTAssertEqual(immersion.kind, 1)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 1920, height: 1080, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: position, forward: SIMD3(0, 0, 1), aspect: 16 / 9, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.view.animatedTextures = false
        var dryTimes: [Double] = []
        var wetTimes: [Double] = []
        for i in 0..<24 {
            for wet in i.isMultiple(of: 2) ? [false, true] : [true, false] {
                frame.fog = wet ? immersion.fog : .zero
                let time = try await render(frame, using: renderer)
                if i >= 4 {
                    if wet { wetTimes.append(time) } else { dryTimes.append(time) }
                }
            }
        }
        for wet in [false, true] {
            frame.fog = wet ? immersion.fog : .zero
            await renderer.capture(to: URL(fileURLWithPath: "/tmp/structura-fluid-world-\(wet ? "water" : "off").png"))
            _ = try await render(frame, using: renderer)
        }
        let report =
            "FLUID_WORLD_GPU A, R512, 1920x1080, 20 alternating pairs, median dry \(dryTimes.sorted()[10]) ms, wet \(wetTimes.sorted()[10]) ms; max dry \(dryTimes.max()!) ms, wet \(wetTimes.max()!) ms"
        print(report)
        try report.write(toFile: "/tmp/structura-fluid-world-gpu.txt", atomically: true, encoding: .utf8)
        await renderer.finish()
        await products.finish()
    }

    func testWaterAndLavaUseTheScenePassAndDisableRestoresTheImage() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let column = ChunkColumn(
            address: ColumnAddress(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [stone], indices: Array(repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0)
        let packet = TerrainMesher.build(column, neighbors: [:], materials: materials)
        _ = await renderer.retain([column.address], revision: 1)
        _ = try await renderer.install(packet)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 1024, height: 768, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(8, 8, -24), forward: SIMD3(0, 0, 1), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        _ = try await render(frame, using: renderer)
        let dry = pixels(texture)
        XCTAssertNotEqual(pixel(dry, x: 512, y: 384), pixel(dry, x: 0, y: 0))
        frame.fog = SIMD4(0.00152, 0.00152, 0.0331, 1 / 60)
        _ = try await render(frame, using: renderer)
        let wet = pixels(texture)
        let center = pixel(wet, x: 512, y: 384)
        XCTAssertLessThan(center[2], pixel(dry, x: 512, y: 384)[2])
        XCTAssertGreaterThan(center[0], center[2])
        XCTAssertNotEqual(pixel(wet, x: 0, y: 0), pixel(dry, x: 0, y: 0))
        frame.fog = SIMD4(0.3185, 0.01033, 0, 0.5)
        _ = try await render(frame, using: renderer)
        let lava = pixels(texture)
        XCTAssertEqual(pixel(lava, x: 512, y: 384), pixel(lava, x: 0, y: 0))
        XCTAssertGreaterThan(pixel(lava, x: 512, y: 384)[2], 140)
        frame.fog = .zero
        _ = try await render(frame, using: renderer)
        XCTAssertEqual(pixels(texture), dry)
        var dryTimes: [Double] = []
        var wetTimes: [Double] = []
        for _ in 0..<20 {
            frame.fog = .zero
            dryTimes.append(try await render(frame, using: renderer))
            frame.fog = SIMD4(0.00152, 0.00152, 0.0331, 1 / 60)
            wetTimes.append(try await render(frame, using: renderer))
        }
        let report = "FLUID_GPU 1024x768 one cube, 20 pairs, median dry \(dryTimes.sorted()[10]) ms, wet \(wetTimes.sorted()[10]) ms"
        print(report)
        try report.write(toFile: "/tmp/structura-fluid-gpu.txt", atomically: true, encoding: .utf8)
        await renderer.finish()
    }

    private func render(_ frame: DrawableFrame, using renderer: MetalRenderer) async throws -> Double {
        let result: (Double, String?) = await withCheckedContinuation { done in
            Task { await renderer.draw(frame) { time, error in done.resume(returning: (time, error)) } }
        }
        if let error = result.1 { throw WorldError.invalid(error) }
        return result.0
    }

    private func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var values = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&values, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return values
    }

    private func pixel(_ values: [UInt8], x: Int, y: Int) -> [UInt8] {
        let offset = (y * 1024 + x) * 4
        return Array(values[offset..<offset + 4])
    }
}
