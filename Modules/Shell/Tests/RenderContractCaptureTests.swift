import Analysis
import Assets
import CryptoKit
import Formats
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@MainActor final class RenderContractCaptureTests: XCTestCase {
    private final class Scene {
        let name: String
        var frame: DrawableFrame
        init(_ name: String, _ frame: DrawableFrame) {
            self.name = name
            self.frame = frame
        }
    }

    private final class Fixture {
        let materials: MaterialLibrary
        let texture: any MTLTexture
        let packet: TerrainPacket
        let cachePacket: TerrainPacket
        let isolationPackets: [TerrainPacket]
        let value: BlockClipboard
        let camera: CameraSnapshot
        let bounds = BlockSelection(.init(x: 2, y: 0, z: 2), .init(x: 13, y: 6, z: 13))
        let entity: WorldEntity

        init() throws {
            let materials = try TestResources.java1211Materials()
            self.materials = materials
            let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 512, height: 320, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let palette = try ["air", "stone", "water[level=0]", "oak_leaves[persistent=true]", "oak_stairs[facing=east]", "oak_slab[type=bottom]", "glass"].map
            { try BlockCatalog.resolve($0) }
            var indices = [UInt32](repeating: 0, count: 16 * 8 * 16)
            func put(_ x: Int, _ y: Int, _ z: Int, _ state: UInt32) { indices[x + z * 16 + y * 256] = state }
            for z in 0..<16 { for x in 0..<16 { put(x, 0, z, 1) } }
            for y in 1..<5 {
                for z in 6..<11 { put(2, y, z, 1) }
                for x in 2..<8 { put(x, y, 10, 1) }
            }
            for z in 2..<6 { for x in 4..<9 { put(x, 1, z, 2) } }
            for x in 8..<13 { put(x, 2, 7, 3) }
            put(3, 1, 4, 1)
            put(4, 1, 8, 4)
            put(5, 1, 8, 5)
            put(6, 1, 8, 1)
            put(8, 1, 10, 6)
            let node: NBT = .compound(["id": .string("minecraft:zombie"), "Pos": .list(type: 6, [.double(10.5), .double(1), .double(10.5)])])
            entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
            value = BlockClipboard(dataVersion: 3955, size: SIMD3(16, 8, 16), palette: palette, indices: indices, objects: [], entities: [node])
            let column = try XCTUnwrap(ClipboardColumns.build(value)[.init(x: 0, z: 0)])
            let page = try XCTUnwrap(column.sections[0])
            let root = NBT.compound([
                "DataVersion": .int(3955), "xPos": .int(0), "zPos": .int(0), "isLightOn": .byte(1),
                "sections": .list(
                    type: 10,
                    [
                        .compound([
                            "Y": .byte(0), "block_states": AnvilWriter.blockStates(page), "SkyLight": .bytes(Data(repeating: 0xcc, count: 2048)),
                            "BlockLight": .bytes(Data(repeating: 0x32, count: 2048)),
                        ])
                    ]),
            ])
            let lit = try AnvilReader.column(root, address: column.address, sourceBytes: 0, fingerprint: 0)
            var terrain = TerrainMesher.build(lit, neighbors: [:], materials: materials)
            terrain.weather = (0..<256).map { WeatherColumn(x: $0 % 16, z: $0 / 16, height: 1, temperature: $0 % 16 < 8 ? 0.8 : -0.5) }
            cachePacket = terrain
            var cutIndices: [UInt32] = []
            for y in 0..<7 { for z in 2...13 { for x in 2...13 { cutIndices.append(indices[x + z * 16 + y * 256]) } } }
            let cut = BlockClipboard(dataVersion: 3955, size: SIMD3(12, 7, 12), palette: palette, indices: cutIndices, objects: [])
            let cutColumns = try ClipboardColumns.build(cut, at: .init(x: 2, y: 0, z: 2))
            isolationPackets = cutColumns.values.map { TerrainMesher.build($0, neighbors: cutColumns, materials: materials) }
            var objects = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: terrain, column: column)
            let effect: NBT = .compound([
                "id": .string("minecraft:area_effect_cloud"), "Pos": .list(type: 6, [.double(7), .double(1), .double(7)]), "Radius": .float(2),
            ])
            objects.effects = [try XCTUnwrap(EntityEffect.read(XCTUnwrap(WorldEntity.read(.list(type: 10, [effect])).first)))]
            packet = objects
            let eye = SIMD3<Double>(22, 13, -12)
            let center = SIMD3<Double>(7.5, 2.5, 7.5)
            camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(center - eye)), aspect: 1.6, inputAt: nil)
        }

        func frame() -> DrawableFrame {
            var frame = DrawableFrame(texture: texture, camera: camera)
            frame.time = 0.375
            frame.effectTime = 0.5
            frame.view.animatedTextures = false
            return frame
        }

        func scenes() throws -> [Scene] {
            let plain = Scene("terrain-ao-water-cutout-clipped-face", frame())
            let lit = Scene("saved-light", frame())
            lit.frame.view.savedLighting = true
            let noAO = Scene("ambient-occlusion-off", frame())
            noAO.frame.view.ambientOcclusion = false
            let clip = Scene("clip", frame())
            clip.frame.clip = SIMD4(1, 0, 0, -Float(6 - camera.position.x))
            let day = Scene("day-preview", frame())
            day.frame.view.dayTime = 6000
            let night = Scene("night-preview", frame())
            night.frame.view.dayTime = 18000
            let grid = Scene("surface-grid", frame())
            grid.frame.view.surfaceGrid = true
            let build = Scene("build-grid-guides-selection", frame())
            build.frame.guides = GuideLines(chunks: true, sections: true, height: 0...31, buildPlane: bounds, planeY: 1)
            build.frame.selection = SelectionOverlay(selection: bounds, preview: false, erase: false)
            let orthoCamera = CameraSnapshot(position: camera.position, forward: camera.forward, aspect: 1.6, inputAt: nil, orthographicSpan: 24)
            let ortho = Scene("orthographic-grid", DrawableFrame(texture: texture, camera: orthoCamera))
            ortho.frame.time = 0.375
            ortho.frame.effectTime = 0.5
            ortho.frame.view.animatedTextures = false
            ortho.frame.view.surfaceGrid = true
            let wet = Scene("underwater-fog", frame())
            wet.frame.fog = SIMD4(0.00152, 0.00152, 0.0331, 1 / 60)
            let sky = Scene("atmosphere", frame())
            sky.frame.dimensionID = "minecraft:overworld"
            sky.frame.worldEnvironment = WorldEnvironment(time: 6000, raining: false, thundering: false)
            sky.frame.biome = "minecraft:plains"
            sky.frame.view.dayTime = 6000
            sky.frame.view.clouds = true
            let weather = Scene("rain-snow-weather", sky.frame)
            weather.frame.worldEnvironment = WorldEnvironment(time: 6000, raining: true, thundering: true)
            weather.frame.view.weather = true
            return [plain, lit, noAO, clip, day, night, grid, build, ortho, wet, sky, weather] + (try interactionScenes())
        }

        private func interactionScenes() throws -> [Scene] {
            let filled = Scene("filled-selection", frame())
            filled.frame.selection = SelectionOverlay(selection: bounds, preview: true, erase: false)
            let outlines = Scene("bounds-pending-hover-stamps", frame())
            outlines.frame.bounds = bounds
            outlines.frame.selection = SelectionOverlay(selection: bounds, preview: false, erase: false)
            outlines.frame.pending = BlockSelection(.init(x: 4, y: 1, z: 4), .init(x: 8, y: 3, z: 8))
            outlines.frame.hover = OutlineBox(BlockSelection(.init(x: 6, y: 1, z: 8), .init(x: 6, y: 1, z: 8)))
            outlines.frame.stampBounds = [BlockSelection(.init(x: 10, y: 1, z: 3), .init(x: 12, y: 3, z: 5))]
            let paint = Scene("paint-brush", frame())
            let center = BlockPosition(x: 7, y: 1, z: 7)
            let settings = BrushSettings(radius: 2, shape: .sphere)
            paint.frame.brush = BrushCursor(center: center, settings: settings, erase: false)
            let erase = Scene("erase-brush", frame())
            erase.frame.brush = BrushCursor(center: center, settings: settings, erase: true)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            let shape = try XCTUnwrap(EntityShape.build(mesh, origin: entity.position))
            let aura = Scene("hovered-object-aura", frame())
            aura.frame.auras = [EntityAura(shape: shape, selected: false)]
            let selected = Scene("selected-object-aura", frame())
            selected.frame.auras = [EntityAura(shape: shape, selected: true)]
            let box = try XCTUnwrap(EntityBounds.box(entity))
            selected.frame.selection = SelectionOverlay(
                selection: bounds, preview: false, erase: false, box: OutlineBox(lower: box.0, upper: box.1))
            let strokes = Scene("terrain-entity-strokes", paint.frame)
            strokes.frame.auras = aura.frame.auras
            strokes.frame.strokeOutline = try XCTUnwrap(BrushStrokeOutline.build([center]))
            var markers = EntityStrokePreview(origin: .zero)
            markers.append(entity, translatedBy: .zero)
            strokes.frame.entityStroke = markers
            return [filled, outlines, paint, erase, aura, selected, strokes]
        }
    }

    func testOffscreenFrameCorpus() async throws {
        let fixture = try Fixture()
        XCTAssertTrue(fixture.packet.opaque.contains { $0.savedLight != nil })
        XCTAssertFalse(fixture.packet.translucent.isEmpty)
        XCTAssertFalse(fixture.packet.weather.isEmpty)
        let renderer = try MetalRenderer(device: fixture.texture.device, materials: fixture.materials, openedAt: 0)
        _ = await renderer.retain([fixture.packet.address], revision: 1)
        _ = try await renderer.install(fixture.packet)
        let output = ProcessInfo.processInfo.environment["STRUCTURA_RENDER_CONTRACT_OUTPUT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let output { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
        var hashes: [String: String] = [:]
        func save(_ name: String) throws {
            var pixels = [UInt8](repeating: 0, count: fixture.texture.width * fixture.texture.height * 4)
            fixture.texture.getBytes(
                &pixels, bytesPerRow: fixture.texture.width * 4, from: MTLRegionMake2D(0, 0, fixture.texture.width, fixture.texture.height), mipmapLevel: 0)
            let data = Data(pixels)
            hashes[name] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            XCTAssertGreaterThan(Set(pixels).count, 8, name)
            if let output {
                try data.write(to: output.appendingPathComponent(name + ".bgra"))
                for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
                try ExportImages.png(pixels, width: fixture.texture.width, height: fixture.texture.height).write(
                    to: output.appendingPathComponent(name + ".png"))
            }
        }
        for scene in try fixture.scenes() {
            if let brush = scene.frame.brush { await renderer.prepareBrush(brush.settings) }
            try await draw(scene.frame, renderer: renderer)
            try save(scene.name)
        }
        let isolated = AsyncTestCheckpoint(try await renderer.prepareIsolation(fixture.isolationPackets))
        let isolation = Scene("isolate", fixture.frame())
        isolation.frame.isolation = fixture.bounds
        isolation.frame.isolatedTerrain = isolated.value
        try await draw(isolation.frame, renderer: renderer)
        try save(isolation.name)
        let before = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [try BlockCatalog.resolve("stone")], indices: [0], objects: [])
        let after = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        let preview = AsyncTestCheckpoint(
            try await renderer.preparePreview(
                PreviewGeometry.build(before: before, after: after, origin: .init(x: 3, y: 1, z: 4), materials: fixture.materials, repairNeighbors: false)))
        let erase = Scene("erase-preview", fixture.frame())
        erase.frame.preview = preview.value
        try await draw(erase.frame, renderer: renderer)
        try save(erase.name)
        if let preview = preview.value {
            await renderer.commitPreview(preview, revision: 2, addresses: [fixture.packet.address])
            try await draw(fixture.frame(), renderer: renderer)
            try save("accepted-erase-preview")
        } else {
            XCTFail("Missing erase preview")
        }
        let model = AsyncTestCheckpoint(
            try SelectionModel.build(SurfaceMesh.build(entity: fixture.entity, materials: fixture.materials), materials: fixture.materials))
        XCTAssertFalse(model.value.motions.isEmpty)
        let ready = try await renderer.prepareModel(model.value)
        for time in [0.0, 0.75] {
            let eye = model.value.center + SIMD3<Float>(3, 2, -4) * model.value.radius
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    await renderer.drawModel(
                        ModelFrame(
                            texture: fixture.texture, eye: eye, center: model.value.center, aspect: 1.6, animatedEntities: true, time: time, hurtProgress: 0.4),
                        model: ready, onFailure: { XCTFail($0) }
                    ) { done.resume() }
                }
            }
            try save(time == 0 ? "model-animation-0" : "model-animation-075")
        }
        XCTAssertNotEqual(hashes["model-animation-0"], hashes["model-animation-075"])
        XCTAssertNotEqual(hashes["isolate"], hashes["terrain-ao-water-cutout-clipped-face"])
        XCTAssertNotEqual(hashes["surface-grid"], hashes["terrain-ao-water-cutout-clipped-face"])
        for name in [
            "filled-selection", "bounds-pending-hover-stamps", "paint-brush", "erase-brush", "hovered-object-aura", "selected-object-aura",
            "terrain-entity-strokes",
        ] {
            XCTAssertNotEqual(hashes[name], hashes["terrain-ao-water-cutout-clipped-face"], name)
        }
        XCTAssertNotEqual(hashes["paint-brush"], hashes["erase-brush"])
        XCTAssertNotEqual(hashes["hovered-object-aura"], hashes["selected-object-aura"])
        if let output {
            let record = try XCTUnwrap(TerrainPacketCodec.encode(fixture.cachePacket))
            try record.write(to: output.appendingPathComponent("terrain-recipe27.bin"))
            try JSONSerialization.data(
                withJSONObject: ["width": fixture.texture.width, "height": fixture.texture.height, "frames": hashes], options: [.prettyPrinted, .sortedKeys]
            ).write(to: output.appendingPathComponent("frames.json"))
        }
        await renderer.finish()
    }

    func testCacheCreatedBeforeSharedShaderContractIsAccepted() throws {
        let materials = try TestResources.java1211Materials()
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/terrain-recipe27.bin")
        let packet = try TerrainPacketCodec.decode(
            Data(contentsOf: url), address: .init(x: 0, z: 0),
            layerCount: materials.textures.count, modelCount: materials.models?.quads.count ?? 0)
        func bytes<T>(_ values: [T]) -> Data { values.withUnsafeBytes { Data($0) } }
        let geometry = bytes(packet.opaque) + bytes(packet.translucent) + bytes(packet.objects) + bytes(packet.overlays)
        XCTAssertEqual(packet.opaque.count, 654)
        XCTAssertEqual(packet.translucent.count, 36)
        XCTAssertTrue(packet.overlays.isEmpty)
        XCTAssertTrue(packet.objects.isEmpty)
        XCTAssertEqual(
            SHA256.hash(data: geometry).map { String(format: "%02x", $0) }.joined(),
            "683ab20b9509ac5995d4c231423c0e009335b0bd0911583da877cf0d6733ea06")
        XCTAssertEqual(packet.weather, (0..<256).map { WeatherColumn(x: $0 % 16, z: $0 / 16, height: 1, temperature: $0 % 16 < 8 ? 0.8 : -0.5) })
        XCTAssertEqual(packet.minimumY, 0)
        XCTAssertEqual(packet.maximumY, 5)
        XCTAssertEqual(packet.sourceFingerprint, 0)
        XCTAssertTrue(packet.approximateStates.isEmpty)
        XCTAssertTrue(packet.issues.isEmpty)
        XCTAssertTrue(packet.entityRanges.isEmpty)
        XCTAssertTrue(packet.motions.isEmpty)
        XCTAssertTrue(packet.effects.isEmpty)
    }

    func testSelectionAndGuidesFrameCost() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let fixture = try Fixture()
        let renderer = try MetalRenderer(device: fixture.texture.device, materials: fixture.materials, openedAt: 0, diagnostics: benchmark.mode)
        _ = await renderer.retain([fixture.packet.address], revision: 1)
        _ = try await renderer.install(fixture.packet)
        let names: Set<String> = ["bounds-pending-hover-stamps", "terrain-entity-strokes", "build-grid-guides-selection", "rain-snow-weather"]
        let scenes = try fixture.scenes().filter { names.contains($0.name) }
        XCTAssertEqual(scenes.count, names.count)
        let recipe = try XCTUnwrap(TerrainPacketCodec.encode(fixture.cachePacket))
        for scene in scenes {
            let frame = scene.frame
            if let brush = frame.brush { await renderer.prepareBrush(brush.settings) }
            try await benchmark.measure(
                "guides-32-" + scene.name, fixture: recipe + Data(scene.name.utf8), units: 32, budget: 1000, viewport: "512x320 offscreen",
                operation: {
                    for _ in 0..<32 { try await self.draw(frame, renderer: renderer) }
                },
                verify: { _ in
                    let data = await renderer.report()
                    let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    XCTAssertEqual(report["gpu_in_flight"] as? Int, 0)
                    XCTAssertEqual(report["presented_frames"] as? Int, 0)
                })
        }
        await renderer.finish()
    }

    private func draw(_ frame: DrawableFrame, renderer: MetalRenderer) async throws {
        let error: String? = await withCheckedContinuation { done in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
    }
}
