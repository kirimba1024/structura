import Assets
import MapsCore
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class LightingRegressionTests: XCTestCase {
    func testTimePreviewDimsTerrainAndOldViewPreferencesKeepEditorLighting() throws {
        let white = [UInt8](repeating: 255, count: 1024)
        let editor = try render(texture: white, light: 255, ao: 0)
        let noon = try render(
            texture: white, light: 255, ao: 0, flags: ViewOptions(dayTime: 6000).shaderFlags, daylightLevel: ViewOptions(dayTime: 6000).daylightLevel)
        let night = try render(
            texture: white, light: 255, ao: 0, flags: ViewOptions(dayTime: 18000).shaderFlags, daylightLevel: ViewOptions(dayTime: 18000).daylightLevel)
        XCTAssertEqual(editor, noon)
        XCTAssertLessThan(night[(64 * 128 + 64) * 4], noon[(64 * 128 + 64) * 4] / 2)
        XCTAssertEqual(DaylightPreview(time: -6000).clock, "00:00")
        XCTAssertEqual(DaylightPreview(time: 24000).clock, "06:00")
        XCTAssertEqual(DaylightPreview(time: 6000).brightness, 1)
        let old = Data(
            #"{"faceShading":true,"ambientOcclusion":true,"animatedTextures":true,"fluidFog":true,"showsCreatures":true,"chunkColumns":false,"sectionGrid":false,"surfaceGrid":false}"#
                .utf8)
        let options = try JSONDecoder().decode(ViewOptions.self, from: old)
        XCTAssertNil(options.dayTime)
        XCTAssertNil(options.useWorldTime)
        XCTAssertEqual(options.shaderFlags, ViewOptions().shaderFlags)
    }

    func testClippedFaceUsesTheSameTexelsInMetalInsteadOfStretchingTheTexture() throws {
        var pixels: [UInt8] = []
        for y in 0..<16 { for x in 0..<16 { pixels += [UInt8(x * 16), UInt8(y * 16), 120, 255] } }
        var covered = FaceMask()
        covered.bits[0] = .max
        covered.bits[1] = .max
        let shape = try XCTUnwrap(TerrainFaceClip.remaining(covered, face: 5).first)
        let full = try render(texture: pixels, light: 255, ao: 0)
        let clipped = try render(texture: pixels, light: 255, ao: 0, shape: shape)
        let background = Array(full[0..<4])
        let original = stride(from: 0, to: full.count, by: 4).filter { Array(full[$0..<$0 + 4]) != background }
        let retained = stride(from: 0, to: clipped.count, by: 4).filter { Array(clipped[$0..<$0 + 4]) != background }
        XCTAssertGreaterThan(retained.count, original.count * 4 / 10)
        XCTAssertLessThan(retained.count, original.count * 6 / 10)
        XCTAssertTrue(retained.allSatisfy { Array(clipped[$0..<$0 + 4]) == Array(full[$0..<$0 + 4]) })
    }
    func testSandDirtAndGrassKeepCornerOcclusionUnderWater() throws {
        let materials = try TestResources.java1211Materials()
        for name in ["sand", "dirt", "grass_block"] {
            for turn in 0..<4 {
                for offset in [0, 14, -18] {
                    let state = BlockState(name: "minecraft:" + name, properties: [:])
                    let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
                    let flipX = turn & 1 != 0
                    let flipZ = turn & 2 != 0
                    let wallX = flipX ? 2 : 1
                    let wallZ = flipZ ? 2 : 1
                    let point = BlockPosition(x: offset + (flipX ? 1 : 2), y: 0, z: offset + (flipZ ? 1 : 2))
                    func packet(wet: Bool) throws -> TerrainPacket {
                        var indices = [UInt32](repeating: wet ? 2 : 0, count: 4 * 3 * 4)
                        for y in 0..<3 {
                            for z in 0..<4 {
                                for x in 0..<4 where y == 0 || x == wallX || z == wallZ {
                                    indices[x + z * 4 + y * 16] = 1
                                }
                            }
                        }
                        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(4, 3, 4), palette: [.air, state, water], indices: indices, objects: [])
                        let columns = try ClipboardColumns.build(value, at: .init(x: offset, y: 0, z: offset))
                        let column = try XCTUnwrap(columns[point.column])
                        return TerrainMesher.build(column, neighbors: columns, materials: materials)
                    }
                    let dry = try packet(wet: false)
                    let wet = try packet(wet: true)
                    func corner(_ packet: TerrainPacket) throws -> TerrainQuad {
                        try XCTUnwrap(
                            packet.opaque.first {
                                Int($0.position & 255) == point.x & 15 && Int($0.position >> 24) == point.z & 15 && (($0.position >> 8) & 65535) == 2048
                                    && ($0.surface >> 16 & 7) == 3
                            })
                    }
                    let top = try corner(dry)
                    XCTAssertNotEqual(top.surface & 0x7f80_0000, 0, name)
                    XCTAssertEqual(top.surface, try corner(wet).surface, name)
                    let points: [SIMD4<Float>]
                    if top.shape >= 2, let models = materials.models {
                        let quad = models.quads[Int(top.shape) - 2]
                        points = [quad.p0, quad.p1, quad.p2, quad.p3]
                    } else {
                        points = [SIMD4(0, 1, 1, 0), SIMD4(1, 1, 1, 0), SIMD4(1, 1, 0, 0), SIMD4(0, 1, 0, 0)]
                    }
                    for (index, point) in points.enumerated() {
                        let x = (point.x < 0.5) != flipX
                        let z = (point.z < 0.5) != flipZ
                        let expected: UInt32 = x && z ? 3 : x || z ? 2 : 0
                        XCTAssertEqual(top.surface >> (23 + index * 2) & 3, expected, "\(name) turn \(turn), origin \(offset), world corner \(point)")
                    }
                }
            }
        }
    }

    func testSavedWorldLightIsRetainedWithoutChangingEditorMaterials() throws {
        let grass = BlockState(name: "minecraft:tall_grass", properties: ["half": "lower"])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [grass, BlockState(name: "minecraft:stone", properties: [:])], indices: [0, 1], objects: [])
        let column = try XCTUnwrap(ClipboardColumns.build(value).values.first)
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "tall_grass_bottom", rgba: Array(repeating: 255, count: 1024))], layers: ["tall_grass_bottom": 0])
        let initial = TerrainMesher.build(column, neighbors: [:], materials: materials)
        let root = NBT.compound([
            "DataVersion": .int(3955), "xPos": .int(0), "zPos": .int(0), "isLightOn": .byte(1),
            "sections": .list(
                type: 10,
                [
                    .compound([
                        "Y": .byte(0), "block_states": AnvilWriter.blockStates(try XCTUnwrap(column.sections[0])),
                        "SkyLight": .bytes(Data(repeating: 0, count: 2048)), "BlockLight": .bytes(Data(repeating: 0, count: 2048)),
                    ])
                ]),
        ])
        let darkColumn = try AnvilReader.column(root, address: column.address, sourceBytes: 0, fingerprint: 0)
        let dark = TerrainMesher.build(darkColumn, neighbors: [:], materials: materials)
        func geometry(_ packet: TerrainPacket) -> [[UInt32]] {
            packet.opaque.map { [$0.position, $0.surface & 0x7fff_ffff, $0.tint, $0.shape] }.sorted { $0.lexicographicallyPrecedes($1) }
        }
        XCTAssertEqual(geometry(initial), geometry(dark))
        XCTAssertTrue(initial.opaque.allSatisfy { $0.savedLight == nil })
        XCTAssertTrue(dark.opaque.contains { $0.savedLight == 0 })
        XCTAssertTrue(dark.opaque.allSatisfy { $0.savedLight == nil || $0.savedLight == 0 })
    }

    func testMetalGrassKeepsCutoutAndIgnoresLegacyLightBytes() throws {
        var pixels = [UInt8](repeating: 0, count: 1024)
        for y in 0..<16 {
            for x in 0..<16 where x % 4 < 2 {
                let i = (x + y * 16) * 4
                pixels[i] = 100
                pixels[i + 1] = 190
                pixels[i + 2] = 70
                pixels[i + 3] = 255
            }
        }
        let dark = try render(texture: pixels, light: 0, ao: 0)
        let bright = try render(texture: pixels, light: 255, ao: 0)
        XCTAssertEqual(dark, bright)
        let clear = Array(bright[0..<4])
        let covered = stride(from: 0, to: bright.count, by: 4).filter { Array(bright[$0..<$0 + 4]) != clear }
        XCTAssertGreaterThan(covered.count, 100)
        XCTAssertLessThan(covered.count, 2048)
        XCTAssertTrue(covered.allSatisfy { bright[$0 + 1] > 100 }, "Opaque grass pixels stay green, without black strips")
        XCTAssertTrue(
            (40..<88).contains { x in Array(bright[(64 * 128 + x) * 4..<(64 * 128 + x) * 4 + 4]) == clear }, "Transparent pixels reveal the background")
        let occluded = try render(texture: pixels, light: 255, ao: 3)
        XCTAssertNotEqual(bright, occluded, "AO remains available independently of world light")
    }

    func testAmbientOcclusionDiagonalKeepsRotatedCornersEquallyDark() throws {
        let white = [UInt8](repeating: 255, count: 1024)
        let first = try render(texture: white, light: 255, ao: 0, corners: [0, 3, 0, 3])
        let rotated = try render(texture: white, light: 255, ao: 0, corners: [3, 0, 3, 0])
        let center = [63, 64].flatMap { y in [63, 64].map { x in (y * 128 + x) * 4 } }
        let firstTone = center.reduce(0) { $0 + Int(first[$1]) } / center.count
        let rotatedTone = center.reduce(0) { $0 + Int(rotated[$1]) } / center.count
        XCTAssertLessThan(firstTone, 190, "The shared diagonal must connect the occluded corners")
        XCTAssertEqual(firstTone, rotatedTone, accuracy: 2, "Turning the same corner pattern must not change its central shading")
        var patterned: [UInt8] = []
        for y in 0..<16 { for x in 0..<16 { patterned += [UInt8(x * 16), UInt8(y * 16), 120, 255] } }
        let plain = try render(texture: patterned, light: 255, ao: 0)
        let disabled = try render(texture: patterned, light: 255, ao: 0, corners: [0, 3, 0, 3], flags: ViewOptions(ambientOcclusion: false).shaderFlags)
        XCTAssertEqual(plain, disabled, "Changing the diagonal must preserve texture orientation and the AO toggle")
    }

    func testFaceShadingAndAmbientOcclusionSwitchIndependentlyInMetal() throws {
        let white = [UInt8](repeating: 255, count: 1024)
        let shaded = try render(texture: white, light: 255, ao: 0)
        let flat = try render(texture: white, light: 255, ao: 0, flags: ViewOptions(faceShading: false).shaderFlags)
        XCTAssertGreaterThan(flat[(64 * 128 + 64) * 4], shaded[(64 * 128 + 64) * 4])
        let occluded = try render(texture: white, light: 255, ao: 3, flags: ViewOptions(faceShading: false).shaderFlags)
        XCTAssertLessThan(occluded[(64 * 128 + 64) * 4], flat[(64 * 128 + 64) * 4])
        let bothOff = try render(texture: white, light: 255, ao: 3, flags: ViewOptions(faceShading: false, ambientOcclusion: false).shaderFlags)
        XCTAssertEqual(bothOff, flat)
    }

    func testModernModelTransparencyKeepsTextureAlphaInMetal() throws {
        var pixels = [UInt8](repeating: 255, count: 1024)
        for alpha: UInt8 in [80, 220] {
            for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = alpha }
            let modern = try render(texture: pixels, light: 255, ao: 0, kind: 2 | RenderPreserveTextureAlpha)
            XCTAssertEqual(modern[(64 * 128 + 64) * 4 + 3], alpha, accuracy: 1)
        }
        let legacy = try render(texture: pixels, light: 255, ao: 0, kind: 2)
        XCTAssertEqual(legacy[(64 * 128 + 64) * 4 + 3], 158, accuracy: 1)
    }

    func testSavedLightCanBeEnabledAndDisabledInMetalWithoutChangingTheMesh() throws {
        let white = [UInt8](repeating: 255, count: 1024)
        let flags = RenderSavedLighting
        let dark = try render(texture: white, light: 255, ao: 0, flags: flags, savedLight: 0)
        let torch = try render(texture: white, light: 255, ao: 0, flags: flags, savedLight: 0x0f0f_0f0f)
        let sky = try render(texture: white, light: 255, ao: 0, flags: flags, savedLight: 0xf0f0_f0f0)
        let editor = try render(texture: white, light: 255, ao: 0, savedLight: 0)
        let unavailable = try render(texture: white, light: 255, ao: 0, flags: flags)
        let center = (64 * 128 + 64) * 4
        XCTAssertLessThan(dark[center], torch[center] / 2)
        XCTAssertLessThan(dark[center], sky[center] / 2)
        XCTAssertEqual(editor, unavailable)
        XCTAssertGreaterThan(editor[center], 200)
    }

    func testFogStartIsAppliedAtTheVisiblePointRatherThanItsCorners() throws {
        let white = [UInt8](repeating: 255, count: 1024)
        let flags = RenderDisableFaceShading | RenderDisableAmbientOcclusion
        let clear = try render(texture: white, light: 255, ao: 0, flags: flags)
        let beforeStart = try render(texture: white, light: 255, ao: 0, flags: flags, fog: SIMD4(0.02, 0.05, 0.2, 1), fogStart: 2.05)
        let center = (64 * 128 + 64) * 4
        XCTAssertGreaterThan(clear[center], 240)
        for channel in 0..<4 { XCTAssertEqual(beforeStart[center + channel], clear[center + channel]) }
    }

    private func render(
        texture pixels: [UInt8], light: UInt32, ao: UInt32, corners: [UInt32]? = nil, flags: UInt32 = 0, daylightLevel: UInt32 = 255, kind: UInt32 = 3,
        shape: UInt32 = 0, savedLight: UInt32? = nil, fog: SIMD4<Float> = .zero, fogStart: Float = 0
    ) throws -> [UInt8] {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let library = try device.makeDefaultLibrary(bundle: RenderingResources.bundle)
        let descriptor = MTLRenderPipelineDescriptor()
        let constants = MTLFunctionConstantValues()
        var enabled = true
        for index in 0..<3 { constants.setConstantValue(&enabled, type: .bool, index: index) }
        descriptor.vertexFunction = try library.makeFunction(name: "terrainVertex", constantValues: constants)
        descriptor.fragmentFunction = try library.makeFunction(name: "terrainFragment", constantValues: constants)
        descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm_srgb
        let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let targetDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        targetDescriptor.storageMode = .shared
        targetDescriptor.usage = [.renderTarget]
        let target = try XCTUnwrap(device.makeTexture(descriptor: targetDescriptor))
        let textureDescriptor = MTLTextureDescriptor()
        textureDescriptor.textureType = .type2DArray
        textureDescriptor.pixelFormat = .rgba8Unorm_srgb
        textureDescriptor.width = 16
        textureDescriptor.height = 16
        textureDescriptor.arrayLength = 1
        textureDescriptor.mipmapLevelCount = 5
        textureDescriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: textureDescriptor))
        for (level, bytes) in TextureMipmaps.build(pixels, preserveCoverage: true).enumerated() {
            let width = 16 >> level
            bytes.withUnsafeBytes {
                texture.replace(
                    region: MTLRegionMake2D(0, 0, width, width), mipmapLevel: level, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 4,
                    bytesPerImage: width * width * 4)
            }
        }
        let levels = corners ?? Array(repeating: ao, count: 4)
        let surface = levels.enumerated().reduce(UInt32(5 << 16) | kind << 19) { $0 | $1.element << (23 + $1.offset * 2) }
        var quad = TerrainQuad(position: 2048 << 8, surface: surface, tint: 0x00ff_ffff | light << 24, shape: shape, light: savedLight)
        var camera = CameraFrame(
            right: SIMD4(1, 0, 0, 0), up: SIMD4(0, 1, 0, 0), forward: SIMD4(0, 0, -1, 0), projection: SIMD4(1, 1, 0.05, 0), fog: fog, flags: flags,
            daylightLevel: daylightLevel)
        camera.viewport = SIMD4(128, 128, 0, 0)
        camera.fogStart = fogStart
        var lightmap = AtmosphereState(resources: AtmosphereResources(), dimension: "minecraft:overworld", biome: nil, time: 6000, world: nil, weather: false)
            .lightmap()
        var origin = SIMD4<Float>(-0.5, -0.5, -3, 0)
        var animation = SIMD4<UInt32>.zero
        var model = [Float](repeating: 0, count: 24)
        var maskOffset = SIMD4<Float>.zero
        var mask = SIMD4<Int32>.zero
        var maskSize: UInt32 = 0
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.2, 0.4, 0.7, 1)
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let command = try XCTUnwrap(queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(command.makeRenderCommandEncoder(descriptor: pass))
        encoder.setRenderPipelineState(pipeline)
        encoder.setCullMode(.none)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setVertexBytes(&quad, length: MemoryLayout<TerrainQuad>.stride, index: 0)
        encoder.setVertexBytes(&camera, length: MemoryLayout<CameraFrame>.stride, index: 1)
        encoder.setFragmentBytes(&camera, length: MemoryLayout<CameraFrame>.stride, index: 1)
        encoder.setVertexBytes(&lightmap, length: 4096, index: 5)
        encoder.setVertexBytes(&origin, length: 16, index: 2)
        encoder.setVertexBytes(&model, length: 96, index: 3)
        encoder.setVertexBytes(&maskOffset, length: 16, index: 4)
        encoder.setFragmentBytes(&mask, length: 16, index: 2)
        encoder.setFragmentBytes(&maskSize, length: 4, index: 3)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentTexture(texture, index: 7)
        encoder.setFragmentBytes(&animation, length: 16, index: 0)
        let indices: [UInt16] = [0, 1, 2, 0, 2, 3]
        let indexBuffer = try XCTUnwrap(indices.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: 6, indexType: .uint16, indexBuffer: indexBuffer, indexBufferOffset: 0)
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertNil(command.error)
        var result = [UInt8](repeating: 0, count: 128 * 128 * 4)
        target.getBytes(&result, bytesPerRow: 128 * 4, from: MTLRegionMake2D(0, 0, 128, 128), mipmapLevel: 0)
        return result
    }
}
