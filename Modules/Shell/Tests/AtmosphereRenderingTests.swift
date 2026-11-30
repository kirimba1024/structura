import Assets
import Concurrency
import CryptoKit
import Darwin
import Diagnostics
import Formats
import Meshing
import Metal
import QuartzCore
import RenderStyle
import Rendering
import Streaming
import Synchronization
import TestSupport
import WorldModel
import XCTest
import simd

final class AtmosphereRenderingTests: XCTestCase {
    private final class EffectFixture {
        let data: NBT
        let entity: WorldEntity
        let packet: TerrainPacket
        let geometry: PreviewGeometry
        var frame: DrawableFrame

        init(_ frame: DrawableFrame) throws {
            let data: NBT = .compound([
                "id": .string("minecraft:area_effect_cloud"), "Pos": .list(type: 6, [.double(8), .double(5), .double(8)]), "Radius": .float(2),
            ])
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
            let effect = try XCTUnwrap(EntityEffect.read(entity))
            var packet = TerrainPacket(
                address: .init(x: 0, z: 0), opaque: [], translucent: [], minimumY: 0, maximumY: 8, sourceFingerprint: 0, approximateStates: [])
            packet.effects = [effect]
            self.data = data
            self.entity = entity
            self.packet = packet
            geometry = PreviewGeometry(vertices: [], origin: .zero, changedCells: 1, effects: [effect])
            self.frame = frame
        }
    }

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

    private func setup(installed: Bool = false, fullWorld: Bool = false, width: Int = 320, height: Int = 180, diagnostics: DiagnosticMode = .normal) throws -> (
        MetalRenderer, any MTLTexture
    ) {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(
            device: device, materials: materials(installed: installed, fullWorld: fullWorld), openedAt: CACurrentMediaTime(), diagnostics: diagnostics)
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
        frame.view.dayTime = time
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
        wet.view.dayTime = nil
        wet.view.clouds = true
        _ = try await render(wet, using: renderer)
        let editor = pixels(texture)
        wet.view.weatherMode = .clear
        wet.view.clouds = false
        _ = try await render(wet, using: renderer)
        XCTAssertEqual(zip(editor, pixels(texture)).filter { $0 != $1 }.count, 0, "Editor must hide saved or forced weather and clouds")
        wet.view.dayTime = 6000
        wet.view.weatherMode = nil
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

    func testEffectPreviewRendersWithoutStaticMeshAndAnimationNeverChangesTheEntity() async throws {
        let (renderer, texture) = try setup()
        let fixture = try EffectFixture(frame(texture, position: SIMD3(8, 7, 2), direction: SIMD3(0, -0.2, 1)))
        _ = await renderer.retain([fixture.packet.address], revision: 1)
        _ = try await renderer.install(fixture.packet)
        fixture.frame.view.dayTime = nil
        fixture.frame.effectTime = 0
        _ = try await render(fixture.frame, using: renderer)
        let start = pixels(texture)
        fixture.frame.effectTime = 1
        _ = try await render(fixture.frame, using: renderer)
        XCTAssertGreaterThan(zip(start, pixels(texture)).filter { $0 != $1 }.count, 20)
        let profile = await renderer.liveMetrics().first
        XCTAssertEqual(profile?.effectEmitters, 1)
        fixture.frame.view.effectPreviews = false
        _ = try await render(fixture.frame, using: renderer)
        let hidden = pixels(texture)
        XCTAssertGreaterThan(zip(start, hidden).filter { $0 != $1 }.count, 20)
        let preview = try await renderer.preparePreview(fixture.geometry)
        XCTAssertNotNil(preview)
        fixture.frame.preview = preview
        fixture.frame.view.effectPreviews = true
        fixture.frame.effectTime = 0
        _ = await renderer.retain([], revision: 2)
        _ = try await render(fixture.frame, using: renderer)
        XCTAssertEqual(zip(start, pixels(texture)).filter { $0 != $1 }.count, 0)
        XCTAssertEqual(fixture.entity.data, fixture.data)
        await renderer.finish()
    }

    func testEffectMetadataSurvivesTheDerivedTerrainCache() throws {
        let data: NBT = .compound(["id": .string("minecraft:lightning_bolt"), "Pos": .list(type: 6, [.double(8), .double(5), .double(8)])])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
        var packet = TerrainPacket(
            address: .init(x: 0, z: 0), opaque: [], translucent: [], minimumY: 0, maximumY: 32, sourceFingerprint: 77, approximateStates: [])
        packet.effects = try [XCTUnwrap(EntityEffect.read(entity))]
        let bytes = try XCTUnwrap(TerrainPacketCodec.encode(packet))
        let loaded = try TerrainPacketCodec.decode(bytes, address: packet.address, layerCount: 0)
        XCTAssertEqual(loaded.effects, packet.effects)
        XCTAssertEqual(loaded.sourceFingerprint, 77)
        XCTAssertGreaterThan(loaded.byteCount, 0)
    }

    func testCoveredColumnsAreCulledWithoutMovingOrStretchingTheVisibleImage() async throws {
        let (renderer, texture) = try setup()
        let addresses = Set((-8...8).map { ColumnAddress(x: $0, z: 0) })
        _ = await renderer.retain(addresses, revision: 1)
        for address in addresses {
            let quad = TerrainQuad(
                position: UInt32(70 + 2048) << 8, surface: 3 << 16, tint: UInt32(address.x + 8) * 0x0008_0808 | 0xff70_7070, shape: 0x8000_00ff)
            _ = try await renderer.install(
                TerrainPacket(address: address, opaque: [quad], translucent: [], minimumY: 70, maximumY: 71, sourceFingerprint: 0, approximateStates: []))
        }
        for span in [nil, Float(128)] {
            let camera = CameraSnapshot(
                position: SIMD3(8, 90, -60), forward: simd_normalize(SIMD3<Float>(0, -0.25, 1)), aspect: Float(texture.width) / Float(texture.height),
                inputAt: nil, orthographicSpan: span)
            var submission = DrawableFrame(texture: texture, camera: camera)
            _ = try await render(submission, using: renderer)
            let expected = pixels(texture)
            let full = await renderer.liveMetrics().first?.drawCalls ?? 0
            submission.visibleArea = SIMD4(80, 0, 160, texture.height)
            _ = try await render(submission, using: renderer)
            let actual = pixels(texture)
            let reduced = await renderer.liveMetrics().first?.drawCalls ?? 0
            var changed = 0
            for y in 0..<texture.height {
                for x in 80..<240 {
                    for channel in 0..<4 {
                        let index = (x + y * texture.width) * 4 + channel
                        if expected[index] != actual[index] { changed += 1 }
                    }
                }
            }
            XCTAssertEqual(changed, 0)
            XCTAssertLessThan(reduced, full)
        }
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

    func testCloudsKeepTheirFrameAfterBlendedTerrainAcrossFlightCameras() async throws {
        let (renderer, texture) = try setup()
        let poses: [(SIMD3<Double>, SIMD3<Float>)] = [
            (SIMD3(-230.3, 150.3, 450.7), SIMD3(-0.092, 0.087, -0.992)),
            (SIMD3(8, 193, 8), SIMD3(0, 0, -1)),
            (SIMD3(8, 205, 8), SIMD3(0, -0.3, -1)),
        ]
        for (position, direction) in poses {
            let empty = atmospherePacket(at: position)
            _ = await renderer.retain([empty.address], revision: 1)
            _ = try await renderer.install(empty)
            var submission = frame(texture, position: position, direction: direction)
            _ = try await render(submission, using: renderer)
            let clear = pixels(texture)
            submission.view.clouds = true
            _ = try await render(submission, using: renderer)
            let expected = pixels(texture)
            XCTAssertNotEqual(expected, clear, "Clouds must be visible at \(position)")
            _ = try await renderer.install(atmospherePacket(at: position, blendedFaces: 257))
            _ = try await render(submission, using: renderer)
            XCTAssertEqual(pixels(texture), expected, "Invisible blended geometry must not change clouds at \(position)")
        }
        let metrics = await renderer.liveMetrics()
        XCTAssertTrue(metrics.contains { $0.quads >= 257 })
        await renderer.finish()
    }

    func testCloudsKeepTheirFrameWithTransparencyBuffersSmallerThanAtmosphereUniforms() async throws {
        let (renderer, texture) = try setup()
        let position = SIMD3<Double>(-230.3, 150.3, 450.7)
        let empty = atmospherePacket(at: position)
        _ = await renderer.retain([empty.address], revision: 1)
        _ = try await renderer.install(empty)
        var submission = frame(texture, position: position, direction: SIMD3(-0.092, 0.087, -0.992))
        _ = try await render(submission, using: renderer)
        let clear = pixels(texture)
        submission.view.clouds = true
        _ = try await render(submission, using: renderer)
        let expected = pixels(texture)
        XCTAssertNotEqual(expected, clear)
        let boundary = MemoryLayout<RenderAtmosphereUniforms>.stride / MemoryLayout<UInt32>.stride
        let counts = [1, 7, boundary - 1, boundary]
        for count in counts {
            _ = try await renderer.install(atmospherePacket(at: position, blendedFaces: count))
            _ = try await render(submission, using: renderer)
            let shown = pixels(texture)
            let differences = zip(shown, expected).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
            XCTAssertEqual(differences, 0, "\(count * 4)-byte transparency buffer must not replace atmosphere uniforms")
        }
        let frames = await renderer.recordedFrames(since: 0)
        for count in counts { XCTAssertTrue(frames.contains { $0.quads == count }, "The \(count)-face transparent draw must actually run") }
        await renderer.finish()
    }

    func testWeatherKeepsItsFrameAfterBlendedTerrainWhenCloudsAreDisabled() async throws {
        let (renderer, texture) = try setup()
        let position = SIMD3<Double>(8, 5, 8)
        let empty = atmospherePacket(at: position, weather: true)
        _ = await renderer.retain([empty.address], revision: 1)
        _ = try await renderer.install(empty)
        let clear = frame(texture, position: position, direction: SIMD3(0, 0, -1))
        _ = try await render(clear, using: renderer)
        let dry = pixels(texture)
        let wet = frame(texture, raining: true, position: position, direction: SIMD3(0, 0, -1))
        _ = try await render(wet, using: renderer)
        let expected = pixels(texture)
        XCTAssertNotEqual(expected, dry)
        _ = try await renderer.install(atmospherePacket(at: position, blendedFaces: 257, weather: true))
        _ = try await render(wet, using: renderer)
        XCTAssertEqual(pixels(texture), expected)
        let metrics = await renderer.liveMetrics()
        XCTAssertTrue(metrics.contains { $0.quads >= 257 })
        await renderer.finish()
    }

    func testWeatherKeepsItsFrameWithSmallTransparencyBuffersAndNoClouds() async throws {
        let (renderer, texture) = try setup()
        let position = SIMD3<Double>(8, 5, 8)
        let empty = atmospherePacket(at: position, weather: true)
        _ = await renderer.retain([empty.address], revision: 1)
        _ = try await renderer.install(empty)
        let dry = frame(texture, position: position, direction: SIMD3(0, 0, -1))
        _ = try await render(dry, using: renderer)
        let clear = pixels(texture)
        let wet = frame(texture, raining: true, position: position, direction: SIMD3(0, 0, -1))
        _ = try await render(wet, using: renderer)
        let expected = pixels(texture)
        XCTAssertNotEqual(expected, clear)
        let boundary = MemoryLayout<RenderAtmosphereUniforms>.stride / MemoryLayout<UInt32>.stride
        let counts = [1, 7, boundary - 1, boundary]
        for count in counts {
            _ = try await renderer.install(atmospherePacket(at: position, blendedFaces: count, weather: true))
            _ = try await render(wet, using: renderer)
            let differences = zip(pixels(texture), expected).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
            XCTAssertEqual(differences, 0, "Rain must keep its frame after a \(count * 4)-byte transparency buffer")
        }
        let frames = await renderer.recordedFrames(since: 0)
        for count in counts { XCTAssertTrue(frames.contains { $0.quads == count }, "The \(count)-face transparent draw must actually run") }
        await renderer.finish()
    }

    private func atmospherePacket(at position: SIMD3<Double>, blendedFaces: Int = 0, weather: Bool = false) -> TerrainPacket {
        var quads: [TerrainQuad] = []
        if blendedFaces > 0 {
            for index in 0..<(blendedFaces - 1) {
                quads.append(
                    TerrainQuad(
                        position: RenderPackPosition(UInt32(index % 16), Int32(index / 32), UInt32(14 + index / 16 % 2)),
                        surface: 3 << 16, tint: 0xffff_ffff, shape: 0x8000_00ff))
            }
            quads.append(
                TerrainQuad(position: RenderPackPosition(8, Int32(floor(position.y)), 14), surface: 3 << 16, tint: 0xffff_ffff, shape: 0x8000_00ff))
        }
        var packet = TerrainPacket(
            address: .init(x: Int(floor(position.x / 16)), z: Int(floor(position.z / 16))), opaque: [], translucent: quads,
            minimumY: 0, maximumY: max(8, Int(ceil(position.y)) + 1), sourceFingerprint: 0, approximateStates: [])
        if weather { packet.weather = (0..<256).map { WeatherColumn(x: $0 % 16, z: $0 / 16, height: 0, temperature: 0.8) } }
        return packet
    }

    func testNightCloudsBlendOverTerrainWhenLookingDownFromAboveThem() async throws {
        let (renderer, texture) = try setup()
        let address = ColumnAddress(x: 3, z: 0)
        _ = await renderer.retain([address], revision: 1)
        let top = TerrainQuad(position: UInt32(190 + 2048) << 8, surface: 3 << 16, tint: 0xff20_20ff, shape: 0x8000_00ff)
        let packet = TerrainPacket(address: address, opaque: [top], translucent: [], minimumY: 190, maximumY: 191, sourceFingerprint: 0, approximateStates: [])
        _ = try await renderer.install(packet)
        var submission = frame(texture, time: 18000, position: SIMD3(58, 197, 8), direction: SIMD3(0, -1, 0.01))
        submission.view.clouds = true
        _ = try await render(submission, using: renderer)
        let values = pixels(texture)
        let red = stride(from: 0, to: values.count, by: 4).reduce(0) { $0 + Int(values[$1 + 2]) }
        let blue = stride(from: 0, to: values.count, by: 4).reduce(0) { $0 + Int(values[$1]) }
        XCTAssertGreaterThan(red * 2, blue * 3)
        submission.view.clouds = false
        _ = try await render(submission, using: renderer)
        XCTAssertNotEqual(values, pixels(texture))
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

    func testOptionalRiverLightingAndWorldFrameCosts() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_ATMOSPHERE_WORLD"], ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE"] == "1"
        else {
            throw XCTSkip("Explicit read-only world performance scenario")
        }
        let world = URL(fileURLWithPath: path)
        let environment = ProcessInfo.processInfo.environment
        let radius = min(512, max(32, Int(environment["STRUCTURA_ATMOSPHERE_RADIUS"] ?? "192") ?? 192))
        let width = Int(environment["STRUCTURA_ATMOSPHERE_WIDTH"] ?? "1920") ?? 1920
        let height = Int(environment["STRUCTURA_ATMOSPHERE_HEIGHT"] ?? "1080") ?? 1080
        let inset = min((width - 1) / 2, max(0, Int(environment["STRUCTURA_ATMOSPHERE_INSET"] ?? "") ?? Int(Double(width) * 320 / 1512)))
        let mode = DiagnosticMode(rawValue: environment["STRUCTURA_DIAGNOSTICS"] ?? "normal") ?? .normal
        let (renderer, texture) = try setup(installed: true, fullWorld: true, width: width, height: height, diagnostics: mode)
        let center = SIMD3<Double>(-148, 85, 204)
        let preparation = try await prepareWorld(world, using: renderer, center: SIMD3(-148, 100, 100), radius: radius)
        let directory = try TestResources.repositoryURL("build/measurements/world-frames-r\(radius)-\(width)x\(height)-\(mode.rawValue)-compact")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var top = frame(texture, time: 10617, position: center, direction: SIMD3(0, -1, 0.01))
        top.view.animatedTextures = false
        top.view.clouds = false
        top.view.distanceFog = false
        top.view.fluidFog = false
        top.view.savedLighting = true
        _ = try await render(top, using: renderer)
        let saved = pixels(texture)
        top.referenceTerrain = true
        _ = try await render(top, using: renderer)
        XCTAssertEqual(saved, pixels(texture), "Compact and reference shaders must preserve frozen river pixels")
        top.referenceTerrain = false
        let profile = await renderer.liveMetrics().first
        if mode != .off { XCTAssertGreaterThan(profile?.missingLightColumns ?? 0, 0) }
        top.view.savedLighting = false
        _ = try await render(top, using: renderer)
        top.view.savedLighting = true
        _ = try await render(top, using: renderer)
        XCTAssertEqual(saved, pixels(texture), "Restoring saved lighting must restore the same mixed-availability frame")
        let buffer = try XCTUnwrap(saved.withUnsafeBytes { texture.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
        try FrameCapture(
            buffer: buffer, width: texture.width, height: texture.height, stride: texture.width * 4, path: directory.appendingPathComponent("river.png")
        ).save()
        var samples: [String: [Double]] = [:]
        var wall: [String: [Double]] = [:]
        for cycle in 0..<28 {
            let order = ["editor", "world", "reference_world", "clouds", "rain", "cropped_editor", "cropped_world", "cropped_reference_world"]
            let names = cycle.isMultiple(of: 2) ? order : Array(order.reversed())
            for name in names {
                var submission = frame(texture, time: 10617, raining: name == "rain", position: SIMD3(-134, 175, -15), direction: SIMD3(0, 0.1, 1))
                let editor = name.hasSuffix("editor")
                submission.view.dayTime = editor ? nil : 10617
                submission.view.savedLighting = !editor
                submission.view.clouds = name == "clouds" || name == "rain"
                submission.referenceTerrain = name.contains("reference")
                if name.hasPrefix("cropped") { submission.visibleArea = SIMD4(inset, 0, width - inset * 2, height) }
                let started = CACurrentMediaTime()
                let time = try await render(submission, using: renderer)
                let elapsed = (CACurrentMediaTime() - started) * 1000
                if cycle >= 8 {
                    samples[name, default: []].append(time)
                    wall[name, default: []].append(elapsed)
                }
            }
        }
        let report = await renderer.report()
        func summary(_ samples: [String: [Double]]) -> [String: [String: Double]] {
            samples.mapValues { values in
                let ordered = values.sorted()
                return ["p50_ms": ordered[ordered.count / 2], "p95_ms": ordered[Int(Double(ordered.count - 1) * 0.95)], "samples": Double(ordered.count)]
            }
        }
        let data = try JSONSerialization.data(
            withJSONObject: [
                "scope": "Offscreen GPU; no display FPS claim", "world": path,
                "radius": radius, "resolution": [width, height], "visible_width": width - inset * 2, "diagnostics": mode.rawValue,
                "preparation": try JSONSerialization.jsonObject(with: JSONEncoder().encode(preparation)), "gpu": summary(samples),
                "draw_to_complete": summary(wall),
                "renderer": try JSONSerialization.jsonObject(with: report),
            ], options: [.prettyPrinted, .sortedKeys])
        try data.write(to: directory.appendingPathComponent("gpu.json"))
        print("RIVER_GPU " + String(decoding: try JSONSerialization.data(withJSONObject: summary(samples), options: [.sortedKeys]), as: UTF8.self))
        await renderer.finish()
    }

    func testOptionalTerrainFeatureFrameCosts() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STRUCTURA_ATMOSPHERE_WORLD"], let output = environment["STRUCTURA_FPS_FEATURE_OUTPUT"] else {
            throw XCTSkip("Set a read-only world and an output directory for terrain feature measurements")
        }
        let width = 3024
        let height = 1760
        let inset = 640
        let setupStarted = CACurrentMediaTime()
        let (renderer, texture) = try setup(installed: true, fullWorld: true, width: width, height: height)
        let setupMilliseconds = (CACurrentMediaTime() - setupStarted) * 1000
        let preparation = try await prepareWorld(URL(fileURLWithPath: path), using: renderer, center: SIMD3(-148, 100, 100), radius: 512)
        let directory = URL(fileURLWithPath: output, isDirectory: true).appendingPathComponent(
            "\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var samples: [String: [Double]] = [:]
        var wall: [String: [Double]] = [:]
        var digests: [String: String] = [:]
        let names = ["control", "hidden_creatures", "grid", "grid_hidden_creatures"]
        for cycle in 0..<40 {
            for name in names {
                let order = cycle.isMultiple(of: 2) ? [true, false] : [false, true]
                for reference in order {
                    var submission = frame(texture, time: 10617, position: SIMD3(-134, 175, -15), direction: SIMD3(0, 0.1, 1))
                    submission.view.dayTime = nil
                    submission.view.savedLighting = false
                    submission.view.animatedTextures = false
                    submission.view.showsCreatures = !name.contains("hidden")
                    submission.view.surfaceGrid = name.contains("grid")
                    submission.visibleArea = SIMD4(inset, 0, width - inset * 2, height)
                    submission.referenceTerrain = reference
                    submission.presentationState = "Feature-" + name
                    let key = name + (reference ? "-reference" : "-optimized")
                    let started = CACurrentMediaTime()
                    let gpu = try await render(submission, using: renderer)
                    let elapsed = (CACurrentMediaTime() - started) * 1000
                    if cycle >= 8 {
                        samples[key, default: []].append(gpu)
                        wall[key, default: []].append(elapsed)
                    }
                    if cycle == 8 {
                        let bytes = pixels(texture)
                        digests[key] = SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
                        if !reference {
                            let buffer = try XCTUnwrap(
                                bytes.withUnsafeBytes { texture.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
                            try FrameCapture(
                                buffer: buffer, width: width, height: height, stride: width * 4, path: directory.appendingPathComponent(name + ".png")
                            ).save()
                        }
                    }
                }
            }
        }
        for name in names { XCTAssertEqual(digests[name + "-reference"], digests[name + "-optimized"], name) }
        func summary(_ source: [String: [Double]]) -> [String: [String: Any]] {
            source.mapValues { values in
                let ordered = values.sorted()
                return ["p50_ms": ordered[ordered.count / 2], "p95_ms": ordered[Int(Double(ordered.count - 1) * 0.95)], "samples": values]
            }
        }
        let profiles = await renderer.liveMetrics()
        let report: [String: Any] = [
            "scope":
                "Read-only R512 world; offscreen GPU completion; 32 samples after 8 warmups per path; alternating reference/optimized; no live FPS claim. The control already used compact terrain before this change.",
            "pid": ProcessInfo.processInfo.processIdentifier, "device": texture.device.name, "resolution": [width, height], "visible_width": width - inset * 2,
            "setup_ms": setupMilliseconds, "preparation": try JSONSerialization.jsonObject(with: JSONEncoder().encode(preparation)),
            "gpu": summary(samples), "draw_to_complete": summary(wall), "pixels": digests,
            "runtime": try JSONSerialization.jsonObject(with: JSONEncoder().encode(profiles)), "memory": ProcessMemory.read()?.fields ?? [:],
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: directory.appendingPathComponent("frames.json"))
        await renderer.finish()
    }

    func testOptionalDirectionalCullingStudy() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["STRUCTURA_PERFORMANCE"] == "1", let path = environment["STRUCTURA_ATMOSPHERE_WORLD"],
            let output = environment["STRUCTURA_CULLING_OUTPUT"]
        else { throw XCTSkip("Enable optional read-only culling research") }
        let width = 3024
        let height = 1760
        let inset = 640
        let (renderer, texture) = try setup(installed: true, fullWorld: true, width: width, height: height)
        let packets = Mutex<[TerrainPacket]>([])
        let preparation = try await prepareWorld(URL(fileURLWithPath: path), using: renderer, center: SIMD3(-148, 100, 100), radius: 512) { packet in
            packets.withLock { $0.append(packet) }
        }
        let source = packets.withLock { $0 }
        let directory = URL(fileURLWithPath: output).appendingPathComponent("\(ProcessInfo.processInfo.processIdentifier)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var reports: [[String: Any]] = []
        for (name, position, direction, span) in [
            ("forward", SIMD3<Double>(-134, 175, -15), SIMD3<Float>(0, 0.1, 1), nil as Float?),
            ("down", SIMD3<Double>(-134, 175, -15), SIMD3<Float>(0, -0.8, 0.6), nil),
            ("orthographic", SIMD3<Double>(-134, 175, -15), SIMD3<Float>(0.6, -0.6, 0.6), Float(256)),
        ] {
            let camera = CameraSnapshot(
                position: position, forward: simd_normalize(direction), aspect: Float(width) / Float(height), inputAt: nil, orthographicSpan: span)
            let started = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            let filtered = source.map { Self.cullingStudyPacket($0, camera: camera) }
            let filteringCPU = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - started) / 1e6
            var gpu: [String: [Double]] = [:]
            var wall: [String: [Double]] = [:]
            var hashes: [String: String] = [:]
            for cycle in 0..<3 {
                for variant in cycle.isMultiple(of: 2) ? ["full", "filtered"] : ["filtered", "full"] {
                    for packet in variant == "full" ? source : filtered { _ = try await renderer.install(packet) }
                    for sample in 0..<40 {
                        var submission = DrawableFrame(texture: texture, camera: camera)
                        submission.view.animatedTextures = false
                        submission.view.savedLighting = false
                        submission.view.clouds = false
                        submission.visibleArea = SIMD4(inset, 0, width - inset * 2, height)
                        submission.time = 0
                        submission.presentationState = "CullingStudy-" + name + "-" + variant
                        let started = CACurrentMediaTime()
                        let time = try await render(submission, using: renderer)
                        if sample >= 8 {
                            gpu[variant, default: []].append(time)
                            wall[variant, default: []].append((CACurrentMediaTime() - started) * 1000)
                        }
                        if sample == 8 {
                            let bytes = pixels(texture)
                            let hash = SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
                            if let previous = hashes[variant] { XCTAssertEqual(hash, previous) }
                            hashes[variant] = hash
                            if cycle == 0 {
                                let buffer = try XCTUnwrap(
                                    bytes.withUnsafeBytes { texture.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
                                try FrameCapture(
                                    buffer: buffer, width: width, height: height, stride: width * 4,
                                    path: directory.appendingPathComponent(name + "-" + variant + ".png")
                                ).save()
                            }
                        }
                    }
                }
            }
            XCTAssertEqual(hashes["full"], hashes["filtered"], name)
            let profiles = await renderer.liveMetrics()
            reports.append([
                "camera": name, "filtering_cpu_ms": filteringCPU, "gpu_samples_ms": gpu, "draw_to_complete_samples_ms": wall, "pixels": hashes,
                "full_packet_bytes": source.reduce(0) { $0 + $1.byteCount }, "filtered_packet_bytes": filtered.reduce(0) { $0 + $1.byteCount },
                "full_opaque_quads": source.reduce(0) { $0 + $1.opaque.count }, "filtered_opaque_quads": filtered.reduce(0) { $0 + $1.opaque.count },
                "runtime": try JSONSerialization.jsonObject(with: JSONEncoder().encode(profiles)),
            ])
        }
        let report: [String: Any] = [
            "scope":
                "Research ceiling: prefilter known axis-aligned backfaces before upload for each fixed camera. Both variants use current compact shaders. Per-frame dynamic filtering, range preparation and changing-camera costs are not implemented or measured; not a shipped optimization or live FPS measurement.",
            "pid": ProcessInfo.processInfo.processIdentifier, "device": texture.device.name, "resolution": [width, height], "visible_width": width - inset * 2,
            "preparation": try JSONSerialization.jsonObject(with: JSONEncoder().encode(preparation)), "cameras": reports,
            "memory": ProcessMemory.read()?.fields ?? [:],
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: directory.appendingPathComponent("culling.json"))
        await renderer.finish()
    }

    private static func cullingStudyPacket(_ packet: TerrainPacket, camera: CameraSnapshot) -> TerrainPacket {
        func visible(_ quad: TerrainQuad) -> Bool {
            let face = Int((quad.surface >> RenderTerrainFaceShift) & RenderTerrainFaceMask)
            let shape = quad.shape
            guard face < 6,
                shape == 0 || TerrainFaceClip.valid(shape) || shape & RenderMergedShape != 0 && shape & (RenderMergedFluidFlag | RenderLegacyWaterFlag) == 0
            else { return true }
            let axis = face / 2
            let positive = (face ^ (quad.surface & RenderTerrainBackFace == 0 ? 0 : 1)) & 1 != 0
            if camera.orthographicSpan != nil { return positive ? camera.forward[axis] <= 0.00001 : camera.forward[axis] >= -0.00001 }
            let origin = SIMD3(Double(packet.address.x * 16), 0, Double(packet.address.z * 16))
            let block = SIMD3(Double(RenderPositionX(quad.position)), Double(RenderPositionY(quad.position)), Double(RenderPositionZ(quad.position)))
            let plane = origin[axis] + block[axis] + Double(face & 1)
            return positive ? camera.position[axis] >= plane - 0.001 : camera.position[axis] <= plane + 0.001
        }
        var result = TerrainPacket(
            address: packet.address, opaque: packet.opaque.filter(visible), translucent: packet.translucent,
            minimumY: packet.minimumY, maximumY: packet.maximumY, sourceFingerprint: packet.sourceFingerprint, approximateStates: packet.approximateStates,
            objects: packet.objects, entityRanges: packet.entityRanges, overlays: packet.overlays.filter(visible), issues: packet.issues)
        result.billboards = packet.billboards
        result.weather = packet.weather
        result.effects = packet.effects
        return result
    }

    private func prepareWorld(
        _ world: URL, using renderer: MetalRenderer, center: SIMD3<Double> = SIMD3(-1307, 80, 501), radius: Int = TerrainRange.blocks,
        observe: @Sendable (TerrainPacket) -> Void = { _ in }
    ) async throws -> Preparation {
        let started = CACurrentMediaTime()
        let cpu = await ScenarioBenchmark.cpuTime()
        let memory = ProcessMemory.read()?.fields
        let materials = try materials(installed: true, fullWorld: true)
        let products = TerrainProducts(world: world, materials: materials)
        let addresses = TerrainCoordinator.addresses(around: center, radius: radius)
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
                    observe(prepared.packet)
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
