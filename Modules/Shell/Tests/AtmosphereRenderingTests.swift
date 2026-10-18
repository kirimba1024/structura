import Assets
import Diagnostics
import Formats
import Meshing
import Metal
import QuartzCore
import Rendering
import Streaming
import TestSupport
import WorldModel
import XCTest
import simd

final class AtmosphereRenderingTests: XCTestCase {
    private struct Preparation: Encodable, Sendable {
        let wallMilliseconds: Double
        let cpuMilliseconds: Double
        let summedMeshMilliseconds: Double
        let products: TerrainProductStatistics
        let memoryBefore: [String: UInt64]?
        let memoryAfter: [String: UInt64]?
    }

    private func materials(installed: Bool = false, fullWorld: Bool = false) throws -> MaterialLibrary {
        var resources = AtmosphereResources()
        if installed {
            let jar = MinecraftClient.jar("26.3")
            guard FileManager.default.fileExists(atPath: jar.path) else { throw XCTSkip("Optional installed 26.3 client is unavailable") }
            if fullWorld { return try MaterialLibrary.load(from: jar) }
            resources = try AtmosphereResources.load(ZipArchive(url: jar))
        } else {
            for kind in SkyTexture.allCases {
                var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
                for z in 0..<32 {
                    for x in 0..<32 {
                        let i = (x + z * 32) * 4
                        if kind == .clouds {
                            pixels[i] = 255
                            pixels[i + 1] = 255
                            pixels[i + 2] = 255
                            pixels[i + 3] = (x / 4 + z / 4) % 3 == 0 ? 0 : 255
                        } else if kind == .end {
                            pixels[i] = UInt8(70 + (x * 13 + z * 7) % 100)
                            pixels[i + 1] = 45
                            pixels[i + 2] = UInt8(100 + (x * 7 + z * 3) % 120)
                            pixels[i + 3] = 255
                        } else {
                            let visible =
                                kind == .rain ? (x + z) % 5 == 0 : kind == .snow ? x % 7 == 0 && z % 5 == 0 : (8..<24).contains(x) && (8..<24).contains(z)
                            pixels[i] = 255
                            pixels[i + 1] = 255
                            pixels[i + 2] = 255
                            pixels[i + 3] = visible ? 255 : 0
                        }
                    }
                }
                resources.textures[kind] = EnvironmentImage(width: 32, height: 32, pixels: pixels)
            }
        }
        return MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0], atmosphere: resources)
    }

    private func setup(installed: Bool = false, fullWorld: Bool = false, width: Int = 320, height: Int = 180) throws -> (MetalRenderer, any MTLTexture) {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials(installed: installed, fullWorld: fullWorld), openedAt: CACurrentMediaTime())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return (renderer, try XCTUnwrap(device.makeTexture(descriptor: descriptor)))
    }

    private func frame(
        _ texture: any MTLTexture, time: Int = 6000, dimension: String = "minecraft:overworld", raining: Bool = false,
        position: SIMD3<Double> = SIMD3(8, 80, 8), direction: SIMD3<Float> = SIMD3(0, 0.8, -0.6)
    ) -> DrawableFrame {
        let camera = CameraSnapshot(position: position, forward: simd_normalize(direction), aspect: Float(texture.width) / Float(texture.height), inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.worldEnvironment = WorldEnvironment(time: Int64(time), raining: raining, thundering: false)
        frame.dimensionID = dimension
        frame.biome = "minecraft:plains"
        frame.time = 0
        frame.view.clouds = false
        return frame
    }

    @discardableResult private func render(_ frame: DrawableFrame, using renderer: MetalRenderer) async throws -> Double {
        let (time, error) = await withCheckedContinuation { (done: CheckedContinuation<(Double, String?), Never>) in
            Task { await renderer.draw(frame) { time, error in done.resume(returning: (time, error)) } }
        }
        if let error { throw WorldError.invalid(error) }
        return time
    }

    private func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var values = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&values, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return values
    }

    func testDayNightAndThreeDimensionsRenderWithTheScenePass() async throws {
        let (renderer, texture) = try setup()
        _ = try await render(frame(texture), using: renderer)
        let day = pixels(texture)
        _ = try await render(frame(texture, time: 18000), using: renderer)
        let night = pixels(texture)
        XCTAssertNotEqual(day, night)
        let dayLight = stride(from: 0, to: day.count, by: 4).reduce(0) { $0 + Int(day[$1]) + Int(day[$1 + 1]) + Int(day[$1 + 2]) }
        let nightLight = stride(from: 0, to: night.count, by: 4).reduce(0) { $0 + Int(night[$1]) + Int(night[$1 + 1]) + Int(night[$1 + 2]) }
        XCTAssertGreaterThan(dayLight, nightLight * 2)
        _ = try await render(frame(texture, dimension: "minecraft:the_nether"), using: renderer)
        let nether = pixels(texture)
        _ = try await render(frame(texture, time: 18000, dimension: "minecraft:the_nether", raining: true), using: renderer)
        XCTAssertEqual(nether, pixels(texture))
        _ = try await render(frame(texture, dimension: "minecraft:the_end"), using: renderer)
        let end = pixels(texture)
        XCTAssertNotEqual(end, nether)
        XCTAssertNotEqual(end, day)
        XCTAssertGreaterThan(Set(stride(from: 0, to: end.count, by: 4).map { end[$0] }).count, 4)
        await renderer.finish()
    }

    func testWeatherToggleImmediatelyRestoresTheClearFrameAndSkipsCoveredColumns() async throws {
        let (renderer, texture) = try setup()
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        var packet = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [])
        packet.weather = (0..<256).map { WeatherColumn(x: $0 % 16, z: $0 / 16, height: 0, temperature: 0.8) }
        _ = try await renderer.install(packet)
        let clear = frame(texture, position: SIMD3(8, 5, 8), direction: SIMD3(0, 0, 1))
        _ = try await render(clear, using: renderer)
        let before = pixels(texture)
        var wet = clear
        wet.worldEnvironment = WorldEnvironment(time: 6000, raining: true, thundering: true)
        _ = try await render(wet, using: renderer)
        let raining = pixels(texture)
        XCTAssertNotEqual(raining, before)
        wet.view.weather = false
        _ = try await render(wet, using: renderer)
        XCTAssertEqual(pixels(texture), before)
        wet.view.weather = true
        packet.weather = packet.weather.map { WeatherColumn(x: Int($0.cell & 15), z: Int($0.cell >> 4), height: 16, temperature: $0.temperature) }
        _ = try await renderer.install(packet)
        _ = try await render(wet, using: renderer)
        let underRoof = pixels(texture)
        packet.weather = []
        _ = try await renderer.install(packet)
        _ = try await render(wet, using: renderer)
        XCTAssertEqual(pixels(texture), underRoof)
        await renderer.finish()
    }

    func testCloudsAnimateWithoutTerrainReplacementAndTheSwitchRestoresTheImage() async throws {
        let (renderer, texture) = try setup()
        var submission = frame(texture)
        _ = try await render(submission, using: renderer)
        let clear = pixels(texture)
        submission.view.clouds = true
        _ = try await render(submission, using: renderer)
        let clouds = pixels(texture)
        XCTAssertNotEqual(clouds, clear)
        submission.time = 45
        _ = try await render(submission, using: renderer)
        XCTAssertNotEqual(pixels(texture), clouds)
        submission.view.clouds = false
        _ = try await render(submission, using: renderer)
        XCTAssertEqual(pixels(texture), clear)
        let bytes = await renderer.bytes
        XCTAssertEqual(bytes, 0)
        await renderer.finish()
    }

    func testNightCloudsBlendOverTerrainWhenLookingDownFromAboveThem() async throws {
        let (renderer,texture) = try setup()
        let address = ColumnAddress(x: 3,z: 0)
        _ = await renderer.retain([address],revision: 1)
        let top = TerrainQuad(position: UInt32(190+2048)<<8,surface: 3<<16,tint: 0xff2020ff,shape: 0x800000ff)
        let packet = TerrainPacket(address: address,opaque: [top],translucent: [],minimumY: 190,maximumY: 191,sourceFingerprint: 0,approximateStates: [])
        _ = try await renderer.install(packet)
        var submission = frame(texture,time: 18000,position: SIMD3(58,197,8),direction: SIMD3(0,-1,0.01))
        submission.view.clouds = true
        _ = try await render(submission,using: renderer)
        let values = pixels(texture)
        let red = stride(from: 0,to: values.count,by: 4).reduce(0) { $0+Int(values[$1+2]) }
        let blue = stride(from: 0,to: values.count,by: 4).reduce(0) { $0+Int(values[$1]) }
        XCTAssertGreaterThan(red,blue*2)
        await renderer.finish()
    }

    func testOptionalAtmosphereGPUCostAndInstalledClientCaptures() async throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE"] == "1" else {
            throw XCTSkip("Set STRUCTURA_PERFORMANCE=1 for the atmosphere GPU measurement")
        }
        let world = ProcessInfo.processInfo.environment["STRUCTURA_ATMOSPHERE_WORLD"]
        let (renderer, texture) = try setup(installed: true, fullWorld: world != nil, width: 1920, height: 1080)
        let preparation: Preparation?
        if let world {
            preparation = try await prepareWorld(URL(fileURLWithPath: world), using: renderer)
            let bytes = await renderer.bytes
            XCTAssertGreaterThan(bytes, 0)
        } else {
            preparation = nil
        }
        let directory = try TestResources.repositoryURL("build/measurements/atmosphere")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var samples: [String: [Double]] = [:]
        for cycle in 0..<24 {
            for name in cycle.isMultiple(of: 2) ? ["editor", "sky", "clouds", "storm"] : ["storm", "clouds", "sky", "editor"] {
                var submission = frame(texture, raining: name == "storm", position: SIMD3(-1307, 80, 501), direction: SIMD3(0, 0.12, 1))
                if name == "storm" { submission.worldEnvironment = WorldEnvironment(time: 6000, raining: true, thundering: true) }
                submission.view.savedLighting = name != "editor"
                submission.view.clouds = name == "clouds" || name == "storm"
                if name == "editor" { submission.dimensionID = "" }
                let time = try await render(submission, using: renderer)
                if cycle >= 4 { samples[name, default: []].append(time) }
            }
        }
        let skyOnly = try MetalRenderer(device: texture.device, materials: materials(installed: true), openedAt: CACurrentMediaTime())
        for (name, dimension, time) in [
            ("day", "minecraft:overworld", 6000), ("night", "minecraft:overworld", 18000), ("nether", "minecraft:the_nether", 6000),
            ("end", "minecraft:the_end", 6000), ("sun", "minecraft:overworld", 6000), ("moon", "minecraft:overworld", 18000),
            ("storm", "minecraft:overworld", 6000),
        ] {
            let direction: SIMD3<Float> = name == "sun" || name == "moon" ? SIMD3(0, 0.95, 0.31225) : SIMD3(0, 0.12, 1)
            var submission = frame(texture, time: time, dimension: dimension, raining: name == "storm", position: SIMD3(-1307, 80, 501), direction: direction)
            if name == "storm" { submission.worldEnvironment = WorldEnvironment(time: 6000, raining: true, thundering: true) }
            submission.view.savedLighting = true
            submission.view.clouds = true
            _ = try await render(submission, using: dimension == "minecraft:overworld" ? renderer : skyOnly)
            let pixels = pixels(texture)
            let buffer = try XCTUnwrap(
                pixels.withUnsafeBytes { texture.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
            try FrameCapture(
                buffer: buffer, width: texture.width, height: texture.height, stride: texture.width * 4, path: directory.appendingPathComponent(name + ".png")
            ).save()
        }
        await skyOnly.finish()
        var summary: [String: [String: Double]] = [:]
        for (name, values) in samples {
            let sorted = values.sorted()
            summary[name] = ["median_ms": sorted[sorted.count / 2], "max_ms": sorted.last!, "samples": Double(values.count)]
        }
        let bytes = await renderer.bytes
        let data = try JSONSerialization.data(
            withJSONObject: [
                "resolution": [1920, 1080], "world": world ?? "sky only", "radius": world == nil ? 0 : TerrainRange.blocks, "geometry_bytes": bytes,
                "gpu": summary, "preparation": try preparation.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) } ?? NSNull(),
            ], options: [.prettyPrinted, .sortedKeys])
        try data.write(to: directory.appendingPathComponent("gpu.json"))
        print("ATMOSPHERE_GPU " + String(decoding: data, as: UTF8.self))
        await renderer.finish()
    }

    private func prepareWorld(_ world: URL, using renderer: MetalRenderer) async throws -> Preparation {
        let started = CACurrentMediaTime()
        let cpu = await ScenarioBenchmark.cpuTime()
        let memory = ProcessMemory.read()?.fields
        let materials = try materials(installed: true, fullWorld: true)
        let products = TerrainProducts(world: world, materials: materials)
        let addresses = TerrainCoordinator.addresses(around: SIMD3(-1307, 80, 501), radius: TerrainRange.blocks)
        _ = await renderer.retain(Set(addresses), revision: 1)
        let meshMilliseconds = try await withThrowingTaskGroup(of: PreparedTerrain?.self) { group in
            var next = 0
            var meshMilliseconds = 0.0
            func enqueue() {
                guard next < addresses.count else { return }
                let address = addresses[next]
                next += 1
                group.addTask { try await products.prepare(address) }
            }
            for _ in 0..<4 { enqueue() }
            while let prepared = try await group.next() {
                if let prepared {
                    meshMilliseconds += prepared.meshMilliseconds
                    _ = try await renderer.install(prepared.packet)
                }
                enqueue()
            }
            return meshMilliseconds
        }
        await products.finish()
        let elapsed = (CACurrentMediaTime() - started) * 1000
        let cpuElapsed = await ScenarioBenchmark.cpuTime() - cpu
        return await Preparation(
            wallMilliseconds: elapsed, cpuMilliseconds: cpuElapsed, summedMeshMilliseconds: meshMilliseconds,
            products: products.statistics(), memoryBefore: memory, memoryAfter: ProcessMemory.read()?.fields)
    }
}
