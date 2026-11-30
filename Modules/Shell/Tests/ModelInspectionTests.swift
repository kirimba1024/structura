import Analysis
import Assets
import Document
import Formats
import MapsCore
import Meshing
import Metal
import Minecraft
import Rendering
import Streaming
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

final class ModelInspectionTests: XCTestCase {
    private static let resources = Result { try TestResources.materials() }

    func testFailedPreparationKeepsThePreviousHandleUsableAndAllowsRetry() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable") }
        let red = TexturePixels(name: "red", rgba: Array(repeating: [UInt8(255), 0, 0, 255], count: 256).flatMap { $0 })
        let blue = TexturePixels(name: "blue", rgba: Array(repeating: [UInt8(0), 0, 255, 255], count: 256).flatMap { $0 })
        let materials = MaterialLibrary(textures: [red, blue], layers: ["stone": 0, "dirt": 1])
        func model(_ name: String) throws -> SelectionModel {
            try SelectionModel.build(
                BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [BlockState(name: name, properties: [:])], indices: [0], objects: []),
                materials: materials)
        }
        let first = try model("minecraft:stone")
        let second = try model("minecraft:dirt")
        let allocations = Mutex(0)
        let renderer = try MetalRenderer(
            device: device, materials: materials, openedAt: 0,
            modelAllocator: { vertices in
                let fails = allocations.withLock { count in
                    count += 1
                    return count == 3
                }
                if fails { return nil }
                return vertices.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
            })
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 64, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        func render(_ model: RenderModel) async -> [UInt8] {
            let frame = ModelFrame(texture: texture, eye: SIMD3(2, 2, 3), center: first.center, aspect: 1, animatedTextures: false)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: model, completion: { done.resume() }) }
            }
            var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
            texture.getBytes(&pixels, bytesPerRow: 64 * 4, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0)
            return pixels
        }
        let ready = try await renderer.prepareModel(first)
        let original = await render(ready)
        let replacement = SelectionModel(opaque: second.opaque, translucent: second.opaque, center: second.center, radius: second.radius, faces: second.faces)
        do {
            _ = try await renderer.prepareModel(replacement)
            XCTFail("The second buffer allocation must fail")
        } catch { XCTAssertTrue(error.localizedDescription.contains("allocate")) }
        let afterFailure = await render(ready)
        XCTAssertEqual(afterFailure, original)
        let retry = try await renderer.prepareModel(second)
        let retried = await render(retry)
        XCTAssertNotEqual(retried, original)
        await renderer.finish()
    }

    func testGrassOverlayKeepsItsOwnLayerInTerrainCachePreviewAndEveryProjection() throws {
        let materials = try Self.resources.get()
        let state = try BlockCatalog.resolve("minecraft:grass_block")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [state], indices: [0], objects: [])
        let column = try XCTUnwrap(ClipboardColumns.build(value).values.first)
        let packet = TerrainMesher.build(column, neighbors: [:], materials: materials)
        XCTAssertEqual(packet.opaque.count, 6)
        XCTAssertEqual(packet.overlays.count, 4)
        let cached = try TerrainPacketCodec.decode(
            XCTUnwrap(TerrainPacketCodec.encode(packet)), address: column.address, layerCount: materials.textures.count,
            modelCount: materials.models?.quads.count ?? 0)
        func words(_ quads: [TerrainQuad]) -> [SIMD4<UInt32>] { quads.map { SIMD4($0.position, $0.surface, $0.tint, $0.shape) } }
        XCTAssertEqual(words(cached.opaque), words(packet.opaque))
        XCTAssertEqual(words(cached.overlays), words(packet.overlays))
        let mesh = try SurfaceMesh.build(value, materials: materials)
        let model = try SelectionModel.build(mesh, materials: materials)
        XCTAssertEqual(mesh.faces.count, 10)
        XCTAssertEqual(model.opaque.count, 36)
        XCTAssertEqual(model.overlays.count, 24)
        let preview = try PreviewBlocks.build(changed: [.zero], columns: [column.address: column], origin: .zero, materials: materials, check: {})
        XCTAssertEqual(preview.vertices.filter { Int($0.texture.w) & 4 != 0 }.count, 24)
        XCTAssertEqual(preview.vertices.filter { Int($0.texture.w) & 4 == 0 }.count, 36)
        let neighborPreview = try PreviewBlocks.build(
            changed: [.init(x: 1, y: 0, z: 0)], columns: [column.address: column], origin: .zero, materials: materials, check: {})
        XCTAssertEqual(neighborPreview.vertices.filter { $0.texture.w == 6 }.count, 24)
        let reordered = SurfaceMesh(faces: Array(mesh.faces.reversed()), limitations: mesh.limitations)
        for projection in OrthographicProjection.allCases {
            let geometry = MapGeometry(bounds: value.selection(at: .zero), projection: projection, mode: .surface, plane: 0)
            let first = try MapProjectionRaster.selection(mesh, materials: materials, geometry: geometry, origin: .zero, pixelsPerBlock: 32)
            let shuffled = try MapProjectionRaster.selection(reordered, materials: materials, geometry: geometry, origin: .zero, pixelsPerBlock: 32)
            XCTAssertEqual(first.pixels, shuffled.pixels, projection.rawValue)
        }
    }

    @MainActor func testGrassOverlayIsVisibleAndCacheStableFromAllFourWorldDirections() async throws {
        let fixture = try GrassOverlayFixture(materials: Self.resources.get())
        try await fixture.verify()
    }

    @MainActor func testPlayerAndDonkeyPreviewRenderAsCompleteModels() async throws {
        let materials = try Self.resources.get()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 320, height: 240, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let cases = [
            ("player", 0, 0), ("donkey", 0, 0), ("bat", 0, 0),
            ("llama", 0, 0), ("llama", 1, 0), ("llama", 0, -24000), ("llama", 1, -24000),
            ("trader_llama", 0, 0), ("trader_llama", 1, 0), ("trader_llama", 0, -24000), ("trader_llama", 1, -24000),
        ]
        for entry in cases {
            let (kind, chest, age) = entry
            let node: NBT = .compound([
                "id": .string("minecraft:" + kind), "ChestedHorse": .byte(Int8(chest)), "Age": .int(Int32(age)),
                "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Rotation": .list(type: 5, [.float(0), .float(0)]),
            ])
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
            let model = try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials)
            let ready = try await renderer.prepareModel(model)
            let frame = ModelFrame(
                texture: texture, eye: ModelOrbit().eye(center: model.center, radius: model.radius, aspect: 4 / 3, projectionTangent: CameraSnapshot.tangent),
                center: model.center, aspect: 4 / 3, animatedTextures: false)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
            }
            var pixels = [UInt8](repeating: 0, count: 320 * 240 * 4)
            texture.getBytes(&pixels, bytesPerRow: 320 * 4, from: MTLRegionMake2D(0, 0, 320, 240), mipmapLevel: 0)
            let background = Array(pixels[0..<4])
            XCTAssertGreaterThan(stride(from: 0, to: pixels.count, by: 4).filter { Array(pixels[$0..<$0 + 4]) != background }.count, 1000)
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
                let name = kind.contains("llama") ? "\(kind)-chest\(chest)-age\(age)" : kind
                try ExportImages.png(pixels, width: 320, height: 240).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent("preview-" + name + ".png"))
            }
        }
        await renderer.finish()
    }

    func testNativeFlatCreaturePartsKeepTheirTexturesWhenFacesAreReordered() throws {
        let materials = try Self.resources.get()
        for kind in ["bat", "chicken", "cod", "salmon"] {
            let node: NBT = .compound(["id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)])])
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            XCTAssertFalse(mesh.faces.isEmpty)
            XCTAssertTrue(mesh.faces.allSatisfy { !$0.singleSided }, kind)
            let reversed = SurfaceMesh(faces: Array(mesh.faces.reversed()), limitations: mesh.limitations)
            let original = try OrthographicRaster.thumbnail(mesh, materials: materials)
            let shuffled = try OrthographicRaster.thumbnail(reversed, materials: materials)
            XCTAssertTrue(original.pixels == shuffled.pixels, kind)
            XCTAssertGreaterThan(original.pixels.filter { $0 != 0 }.count, 100)
        }
    }

    @MainActor func testBatPreviewFromBothSidesDoesNotDependOnCoplanarFaceOrder() async throws {
        let fixture = try CreaturePlaneScenario(materials: Self.resources.get())
        try await fixture.verify()
        await fixture.renderer.finish()
    }

    func testReferenceCoversEveryBlockAndSeparatesDescriptionsFromPropertiesOffline() throws {
        let materials = try Self.resources.get()
        let guide = try XCTUnwrap(materials.guide)
        let catalog = try BlockCatalog.shared.get()
        for id in catalog.blocks.keys { XCTAssertNotNil(guide.entry(id), id) }
        XCTAssertGreaterThan(guide.entries.count, catalog.blocks.count)
        XCTAssertTrue(guide.entries.contains { $0.description.isEmpty })
        let log = try XCTUnwrap(guide.entry("minecraft:oak_log"))
        XCTAssertEqual(log.properties["axis"], ["x", "y", "z"])
        XCTAssertEqual(log.stateCatalogVersion, catalog.version)
        XCTAssertTrue(log.groupDescription?.contains("axis") == true)
        XCTAssertTrue(guide.entry("minecraft:birch_leaves")?.tags.contains("minecraft:leaves") == true)
        XCTAssertTrue(guide.entry("minecraft:sculk_sensor")?.description.contains("vibration") == true)
        XCTAssertTrue(guide.entry("minecraft:diamond_sword")?.kinds.contains("item") == true)
        XCTAssertTrue(guide.entry("minecraft:salmon")?.kinds.contains("entity") == true)
        XCTAssertEqual(ResourceIdentifier("mod:some_minecraft:item").namespace, "mod")
        XCTAssertEqual("mod:minecraft:block".minecraftPath, "mod:minecraft:block")
    }

    func testEntityOutlineUsesModelFacesAndRayHitsTheSameGeometry() throws {
        let materials = try Self.resources.get()
        for name in ["pig", "salmon", "squid", "ender_dragon"] {
            let entity = try WorldEntity.read(
                .list(type: 10, [.compound(["id": .string("minecraft:" + name), "Pos": .list(type: 6, [.double(-180.5), .double(62), .double(235.5)])])]))[0]
            let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials), name)
            XCTAssertGreaterThan(shape.outlineFaces.count, 6, name)
            XCTAssertEqual(shape.outlineFaces.count, shape.faces.count, name)
            let face = try XCTUnwrap(shape.faces.first)
            let center = face.map { SIMD3<Double>($0) }.reduce(.zero, +) / Double(face.count) + shape.origin
            let normal = simd_normalize(simd_cross(SIMD3<Double>(face[1] - face[0]), SIMD3<Double>(face[2] - face[0])))
            XCTAssertNotNil(shape.intersection(origin: center + normal * 10, direction: -normal), name)
            let span = shape.upper - shape.lower
            if name == "ender_dragon" { XCTAssertGreaterThan(max(span.x, span.z), 5) }
        }
    }

    func testTouchingLeavesHaveOnlyOneFacePerSideOfTheirSharedPlane() throws {
        let materials = try Self.resources.get()
        let state = try BlockCatalog.resolve("minecraft:birch_leaves")
        let single = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [state], indices: [0], objects: [])
        let singleMesh = try SurfaceMesh.build(single, materials: materials)
        XCTAssertEqual(singleMesh.faces.count, 6)
        XCTAssertTrue(singleMesh.faces.allSatisfy(\.material.singleSided))
        XCTAssertEqual(try SelectionModel.build(single, materials: materials, leafBackFaces: true).faces, 12)
        let pair = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [state], indices: [0, 0], objects: [])
        let mesh = try SurfaceMesh.build(pair, materials: materials)
        let shared = mesh.faces.filter { $0.points.allSatisfy { abs($0.x - 1) < 0.0001 } }
        guard shared.count == 2 else { return XCTFail("The shared leaf plane must contain two opposite faces, got \(shared.count)") }
        let normals = shared.map { simd_cross($0.points[1] - $0.points[0], $0.points[2] - $0.points[0]).x }
        XCTAssertLessThan(normals[0] * normals[1], 0)
        let card = try SurfaceMesh.build(pair, materials: materials, leafBackFaces: true)
        XCTAssertEqual(card.faces.filter { $0.points.allSatisfy { $0.x == 1 } }.count, 2)
        let layer = try XCTUnwrap(materials.layers["birch_leaves"])
        let slab = try BlockCatalog.resolve("minecraft:oak_slab[type=bottom,waterlogged=false]")
        let halfCovered = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [state, slab], indices: [0, 1], objects: [])
        let backs = try SurfaceMesh.build(halfCovered, materials: materials, leafBackFaces: true).faces.filter {
            $0.texture == Int(layer) && $0.points.allSatisfy { $0.x == 1 }
                && simd_cross($0.points[1] - $0.points[0], $0.points[2] - $0.points[0]).x < 0
        }
        XCTAssertEqual(backs.count, 1)
        XCTAssertEqual(try XCTUnwrap(backs.first).points.map(\.y).min(), 0.5)
        let mipmaps = TextureMipmaps.build(materials.textures[Int(layer)].rgba, preserveCoverage: true)
        XCTAssertGreaterThanOrEqual(mipmaps.last![3], 128)
    }

    @MainActor func testBirchLeafCardShowsTheNorthBackThroughASouthHole() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable") }
        let materials = try TestResources.java1211Materials()
        let state = try BlockCatalog.resolve("minecraft:birch_leaves")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [state], indices: [0], objects: [])
        let exterior = try SelectionModel.build(SurfaceMesh.build(value, materials: materials), materials: materials)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/birch-leaf-card")) { _ in
            throw WorldError.invalid("A virtual selection must not read the world")
        }
        let projection = ProjectionSession(document: document)
        projection.materials = materials
        projection.showVirtual(value)
        await projection.waitUntilIdle()
        let card = try XCTUnwrap(projection.model, projection.failure ?? projection.status)
        let orbit = ModelOrbit(azimuth: 0, elevation: 0)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .renderTarget
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        for (model, expectedAlpha) in [(exterior, UInt8(0)), (card, 255)] {
            let handle = try await renderer.prepareModel(model)
            let frame = ModelFrame(
                texture: texture,
                eye: orbit.eye(center: model.center, halfExtent: model.halfExtent, aspect: 1, projectionTangent: CameraSnapshot.tangent),
                center: model.center, aspect: 1, animatedTextures: false, time: 0, transparentBackground: true)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    let submitted = await renderer.drawModel(frame, model: handle, onFailure: { XCTFail($0) }) { done.resume() }
                    XCTAssertTrue(submitted)
                }
            }
            var pixel = [UInt8](repeating: 0, count: 4)
            texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(46, 67, 1, 1), mipmapLevel: 0)
            XCTAssertEqual(pixel[3], expectedAlpha)
        }
        await renderer.finish()
    }

    func testAnimatedPreviewChangesPixelsWithoutRebuildingTheMeshAndCanBeDisabled() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable") }
        let red = TexturePixels(name: "first", rgba: Array(repeating: [UInt8(255), 0, 0, 255], count: 256).flatMap { $0 })
        let blue = TexturePixels(name: "second", rgba: Array(repeating: [UInt8(0), 0, 255, 255], count: 256).flatMap { $0 })
        let materials = MaterialLibrary(
            textures: [red, blue], layers: ["stone": 0], animations: [TextureAnimation(base: 0, frames: [0, 1], durations: [1, 1], interpolate: false)])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let model = try SelectionModel.build(value, materials: materials)
        XCTAssertTrue(model.hasAnimatedTextures)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let ready = try await renderer.prepareModel(model)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 64, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        func render(_ time: Double, enabled: Bool) async -> [UInt8] {
            let frame = ModelFrame(texture: texture, eye: SIMD3(2, 2, 3), center: model.center, aspect: 1, animatedTextures: enabled, time: time)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
            }
            var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
            texture.getBytes(&pixels, bytesPerRow: 64 * 4, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0)
            return pixels
        }
        let first = await render(0, enabled: true)
        let second = await render(0.05, enabled: true)
        XCTAssertNotEqual(first, second)
        let paused = await render(0.05, enabled: false)
        XCTAssertEqual(first, paused)
        await renderer.finish()
    }
}

@MainActor private final class GrassOverlayFixture {
    private let renderer: MetalRenderer
    private let texture: any MTLTexture
    private let frames: [DrawableFrame]
    private let packet: TerrainPacket
    private let cached: TerrainPacket
    private let base: TerrainPacket

    init(materials: MaterialLibrary) throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let state = try BlockCatalog.resolve("minecraft:grass_block")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [state], indices: [0], objects: [])
        let column = try XCTUnwrap(ClipboardColumns.build(value).values.first)
        packet = TerrainMesher.build(column, neighbors: [:], materials: materials)
        cached = try TerrainPacketCodec.decode(
            XCTUnwrap(TerrainPacketCodec.encode(packet)), address: column.address, layerCount: materials.textures.count,
            modelCount: materials.models?.quads.count ?? 0)
        var without = packet
        without.overlays = []
        base = without
        renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        frames = Self.frames(texture: texture)
    }

    func verify() async throws {
        _ = await renderer.retain([packet.address], revision: 1)
        do {
            for direction in frames.indices { try await compare(direction: direction) }
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
    }

    private func compare(direction: Int) async throws {
        let original = try await render(packet, direction: direction)
        let restored = try await render(cached, direction: direction)
        let without = try await render(base, direction: direction)
        XCTAssertEqual(original, restored)
        XCTAssertNotEqual(original, without)
    }

    private func render(_ packet: TerrainPacket, direction: Int) async throws -> [UInt8] {
        _ = try await renderer.install([packet], documentRevision: 0)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frames[direction]) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        var pixels = [UInt8](repeating: 0, count: 128 * 128 * 4)
        texture.getBytes(&pixels, bytesPerRow: 128 * 4, from: MTLRegionMake2D(0, 0, 128, 128), mipmapLevel: 0)
        return pixels
    }

    private static func frames(texture: any MTLTexture) -> [DrawableFrame] {
        [SIMD3<Double>(0, 0, -1), SIMD3(0, 0, 1), SIMD3(-1, 0, 0), SIMD3(1, 0, 0)].map { direction in
            let eye = SIMD3<Double>(0.5, 1, 0.5) + direction * 2
            let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(SIMD3<Double>(0.5, 0.5, 0.5) - eye)), aspect: 1, inputAt: nil)
            var frame = DrawableFrame(texture: texture, camera: camera)
            frame.view.animatedTextures = false
            return frame
        }
    }
}
