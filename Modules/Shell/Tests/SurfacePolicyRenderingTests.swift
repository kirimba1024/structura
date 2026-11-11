import Analysis
import Assets
import Formats
import Foundation
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class SurfacePolicyRenderingTests: XCTestCase {
    func testEmissiveObjectsCardsAndPreviewsKeepTheirRGBUnderSavedDarkness() async throws {
        let materials = MaterialLibrary(
            textures: [.init(name: "warm", rgba: Array(repeating: [UInt8(200), 60, 20, 255], count: 256).flatMap { $0 })], layers: [:])
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try texture(device)
        let offset = (target.width / 2 + target.height / 2 * target.width) * 4
        for (emissive, shaded) in [(false, true), (false, false), (true, true)] {
            let surface = SurfaceMaterial(alpha: .blend, cutoff: 0.1, emissive: emissive, shaded: shaded, fadesToBlack: true)
            let object = ObjectQuad(
                points: [.init(9, 8, 8), .init(8, 8, 8), .init(8, 9, 8), .init(9, 9, 8)], uv: [.zero, .zero, .zero, .zero], surface: surface
            ).textured(0).creature().lit(0)
            let packet = TerrainPacket(
                address: .init(x: 0, z: 0), opaque: [], translucent: [], minimumY: 8, maximumY: 9, sourceFingerprint: 0, approximateStates: [],
                objects: [object])
            let terrain = try await renderer.prepareIsolation([packet])
            var shown = frame(target, terrain: terrain, eye: .init(8.5, 8.5, 6), center: .init(8.5, 8.5, 8), origin: 8)
            shown.view.savedLighting = true
            shown.view.faceShading = true
            shown.view.dayTime = 18000
            let world = await pixels(renderer, shown)
            if !emissive {
                XCTAssertLessThan(world[offset + 2], 120)
                continue
            }
            let selection = try SelectionModel.build(.init(faces: [SurfaceMesh.unpack(object, offset: .zero)], limitations: []), materials: materials)
            let ready = try await renderer.prepareModel(selection)
            let card = await modelPixels(
                renderer, model: ready, .init(texture: target, eye: .init(8.5, 8.5, 6), center: .init(8.5, 8.5, 8), aspect: 4 / 3, animatedTextures: false))
            shown.preview = try await renderer.preparePreview(.init(vertices: selection.translucent, origin: .zero, changedCells: 1))
            shown.isolatedTerrain = try await renderer.prepareIsolation([])
            let review = await pixels(renderer, shown)
            XCTAssertGreaterThan(card[offset + 2], 150)
            XCTAssertLessThan(card[offset + 2], 200)
            for image in [world, review] {
                for channel in 0..<3 { XCTAssertLessThanOrEqual(abs(Int(image[offset + channel]) - Int(card[offset + channel])), 2) }
            }
            shown.preview = nil
            shown.isolatedTerrain = terrain
            shown.fog = .init(0.2, 0.6, 0.9, 0.5)
            let faded = await pixels(renderer, shown)
            XCTAssertLessThanOrEqual(faded[offset], 1)
            XCTAssertLessThanOrEqual(faded[offset + 1], 1)
            XCTAssertLessThanOrEqual(faded[offset + 2], 1)
        }
        await renderer.finish()
    }

    func testNativeBreezeSlimeAndFrogWorldFramesMatchTheirCards() async throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try texture(device)
        for kind in ["breeze", "slime", "frog"] {
            let saved = try XCTUnwrap(
                WorldEntity.read(
                    .list(
                        type: 10,
                        [
                            .compound([
                                "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
                                "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
                            ])
                        ])
                ).first)
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            let selection = try SelectionModel.build(mesh, materials: materials)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [saved])
            let packet = try ObjectMesher(library: models, materials: materials).attach(
                to: .init(address: column.address, opaque: [], translucent: [], minimumY: -2, maximumY: 4, sourceFingerprint: 0, approximateStates: []),
                column: column)
            let terrain = try await renderer.prepareIsolation([packet])
            let ready = try await renderer.prepareModel(selection)
            let bounds = try XCTUnwrap(mesh.bounds)
            let center = SIMD3<Double>(selection.center)
            let radius = max(0.5, simd_length(bounds.upper - bounds.lower) / 2)
            let eye = SIMD3<Double>(selection.center + simd_normalize(SIMD3<Float>(0.4, 0.25, -1)) * radius * 3)
            let forward = simd_normalize(selection.center - SIMD3<Float>(eye))
            var shown = frame(target, terrain: terrain, eye: eye, center: center, origin: 0, forward: forward)
            shown.view.faceShading = true
            shown.view.weatherMode = .clear
            shown.view.clouds = false
            let world = await pixels(renderer, shown)
            let card = await modelPixels(
                renderer, model: ready,
                .init(
                    texture: target, eye: SIMD3<Float>(eye), center: selection.center, aspect: 4 / 3, animatedTextures: false, animatedEntities: false, time: 0)
            )
            let changed = stride(from: 0, to: world.count, by: 4).filter { i in (0..<3).contains { abs(Int(world[i + $0]) - Int(card[i + $0])) > 8 } }
            let detail = changed.prefix(3).map { "\($0/4%target.width),\($0/4/target.width):\(Array(world[$0..<$0+4]))/\(Array(card[$0..<$0+4]))" }.joined(
                separator: ";")
            XCTAssertEqual(changed.count, 0, "\(kind) \(detail)")
            let background = Array(world[0..<4])
            XCTAssertGreaterThan(stride(from: 0, to: world.count, by: 4).filter { Array(world[$0..<$0 + 4]) != background }.count, 100, kind)
            try save(world, target: target, name: "native-e-\(kind)-world")
            try save(card, target: target, name: "native-e-\(kind)-card")
        }
        await renderer.finish()
    }

    func testSolidCutoutAndBlendApplyTheirOwnCutoffsAndSides() async throws {
        let levels: [UInt8] = [0, 24, 26, 127, 128, 255]
        let textures = levels.map { alpha in
            TexturePixels(name: "alpha\(alpha)", rgba: Array(repeating: [UInt8(40), 18, 80, alpha], count: 256).flatMap { $0 })
        }
        let materials = MaterialLibrary(textures: textures, layers: [:])
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try texture(device)
        let modes: [BlockSurface] = [.opaque, .cutout, .cutoutMipped, .translucent, .tripwire]
        for (layer, alpha) in levels.enumerated() {
            for mode in modes {
                let quad = TerrainQuad(
                    position: RenderPackPosition(8, 8, 8), surface: UInt32(layer) | 4 << RenderTerrainFaceShift | mode.rawValue << RenderTerrainKindShift,
                    tint: 0xffff_ffff, shape: 0)
                let blend = mode.material.alpha == .blend
                let packet = TerrainPacket(
                    address: .init(x: 0, z: 0), opaque: blend ? [] : [quad], translucent: blend ? [quad] : [], minimumY: 8, maximumY: 9, sourceFingerprint: 0,
                    approximateStates: [])
                let prepared = try await renderer.prepareIsolation([packet])
                let frame = frame(target, terrain: prepared, eye: .init(8.5, 8.5, 6), center: .init(8.5, 8.5, 8), origin: 8)
                let image = await pixels(renderer, frame)
                let center = (target.width / 2 + target.height / 2 * target.width) * 4
                let visible = (0..<3).contains { abs(Int(image[center + $0]) - Int(image[$0])) > 8 }
                let expected = mode == .opaque || (mode == .cutout || mode == .tripwire ? alpha >= 26 : mode == .cutoutMipped ? alpha >= 128 : alpha > 0)
                XCTAssertEqual(visible, expected, "\(mode) / alpha \(alpha)")
                let face = try SurfaceMesh.unpack(quad, offset: .zero, models: [])
                let card = try SelectionModel.build(.init(faces: [face], limitations: []), materials: materials)
                let ready = try await renderer.prepareModel(card)
                let cardFrame = ModelFrame(texture: target, eye: .init(8.5, 8.5, 6), center: .init(8.5, 8.5, 8), aspect: 4 / 3, animatedTextures: false)
                let cardPixels = await modelPixels(renderer, model: ready, cardFrame)
                XCTAssertEqual(isVisible(cardPixels, target), expected, "Card \(mode) / alpha \(alpha)")
                let vertices = card.opaque + card.translucent
                let preview = try await renderer.preparePreview(.init(vertices: vertices, origin: .zero, changedCells: 1))
                let empty = try await renderer.prepareIsolation([])
                var previewFrame = self.frame(target, terrain: empty, eye: .init(8.5, 8.5, 6), center: .init(8.5, 8.5, 8), origin: 8)
                previewFrame.preview = preview
                let previewPixels = await pixels(renderer, previewFrame)
                XCTAssertEqual(isVisible(previewPixels, target), expected, "Preview \(mode) / alpha \(alpha)")
                let object = ObjectQuad(points: Array(face.points), uv: Array(face.uv), surface: face.material).textured(UInt16(layer))
                let objectPacket = TerrainPacket(
                    address: .init(x: 0, z: 0), opaque: [], translucent: [], minimumY: 8, maximumY: 9, sourceFingerprint: 0, approximateStates: [],
                    objects: [object])
                let objects = try await renderer.prepareIsolation([objectPacket])
                let objectPixels = await pixels(renderer, self.frame(target, terrain: objects, eye: .init(8.5, 8.5, 6), center: .init(8.5, 8.5, 8), origin: 8))
                XCTAssertEqual(isVisible(objectPixels, target), expected, "Object \(mode) / alpha \(alpha)")
                if alpha == 255 {
                    let back = await pixels(renderer, self.frame(target, terrain: prepared, eye: .init(8.5, 8.5, 10), center: .init(8.5, 8.5, 8), origin: 8))
                    XCTAssertTrue((0..<3).allSatisfy { abs(Int(back[center + $0]) - Int(back[$0])) <= 1 }, "Backface \(mode)")
                }
                if alpha == 127 {
                    try save(image, target: target, name: "surface-b-control-\(mode)")
                    try save(cardPixels, target: target, name: "surface-c-card-\(mode)")
                    try save(previewPixels, target: target, name: "surface-c-preview-\(mode)")
                    try save(objectPixels, target: target, name: "surface-c-object-\(mode)")
                }
            }
        }
        await renderer.finish()
    }

    func testNativeNeighborFramesKeepTheirResultWhenBlendInputOrderChanges() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try texture(device)
        let scenarios = [
            ("glass", "glass"), ("oak_leaves", "glass"), ("slime_block", "slime_block"), ("honey_block", "honey_block"),
            ("frosted_ice", "frosted_ice"), ("red_stained_glass", "blue_stained_glass"),
        ]
        let views: [(String, SIMD3<Double>)] = [("front", .init(0.4, 0.3, -1)), ("back", .init(-0.5, 0.4, 1)), ("grazing", .init(1, 0.02, 0.1))]
        var results: [[String: Any]] = []
        for (a, b) in scenarios {
            for origin in [7, 15] {
                let started = ProcessInfo.processInfo.systemUptime
                let packets = try packets(a, b, origin: origin, materials: materials)
                let buildMS = (ProcessInfo.processInfo.systemUptime - started) * 1000
                let native = try await renderer.prepareIsolation(packets)
                let inverse = try await renderer.prepareIsolation(
                    packets.map { packet in
                        TerrainPacket(
                            address: packet.address, opaque: Array(packet.opaque.reversed()), translucent: Array(packet.translucent.reversed()),
                            minimumY: packet.minimumY, maximumY: packet.maximumY, sourceFingerprint: packet.sourceFingerprint,
                            approximateStates: packet.approximateStates)
                    })
                for (name, direction) in views {
                    let center = SIMD3<Double>(Double(origin) + 1, 8.5, 8.5)
                    let eye = center + simd_normalize(direction) * 4.5
                    let image = await pixels(renderer, frame(target, terrain: native, eye: eye, center: center, origin: origin))
                    let reordered = await pixels(renderer, frame(target, terrain: inverse, eye: eye, center: center, origin: origin))
                    let changed = stride(from: 0, to: image.count, by: 4).filter { offset in
                        (0..<3).contains { abs(Int(image[offset + $0]) - Int(reordered[offset + $0])) > 8 }
                    }.count
                    let visible = stride(from: 0, to: image.count, by: 4).filter { offset in
                        (0..<3).contains { abs(Int(image[offset + $0]) - Int(image[$0])) > 8 }
                    }.count
                    XCTAssertGreaterThan(visible, 100, "\(a) / \(b) / \(name)")
                    XCTAssertEqual(changed, 0, "\(a) / \(b) / \(origin) / \(name)")
                    results.append([
                        "first": a, "second": b, "chunk_boundary": origin == 15, "view": name,
                        "changed_pixels_above_8": changed, "visible_pixels": visible, "mesh_ms": buildMS,
                        "opaque_quads": packets.reduce(0) { $0 + $1.opaque.count }, "blend_quads": packets.reduce(0) { $0 + $1.translucent.count },
                        "packet_bytes": packets.reduce(0) { $0 + $1.byteCount },
                    ])
                    try save(image, target: target, name: "surface-d-\(a)-\(b)-boundary\(origin == 15)-\(name)")
                }
            }
        }
        await renderer.finish()
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let report: [String: Any] = [
                "scope":
                    "RENDER28-01/D; native material/joins, camera-sorted blend indices, 320x240 offscreen; per-column ordering does not solve intersecting geometry",
                "scenarios": results,
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("surface-d-frames.json"))
        }
    }

    func testNativePotHasStableSolidSidesInWorldAndCard() async throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try texture(device)
        let quads = try XCTUnwrap(library.block(BlockCatalog.resolve("minecraft:decorated_pot")))
        let mesh = SurfaceMesh(faces: quads.map { SurfaceMesh.unpack($0, offset: .zero) }, limitations: [])
        let model = try SelectionModel.build(mesh, materials: materials)
        let reverse = try SelectionModel.build(.init(faces: Array(mesh.faces.reversed()), limitations: []), materials: materials)
        let packet = TerrainPacket(
            address: .init(x: 0, z: 0), opaque: [], translucent: [], minimumY: 8, maximumY: 10, sourceFingerprint: 0, approximateStates: [],
            objects: quads.map { $0.translated(.init(8, 8, 8)) })
        var reversed = packet
        reversed.objects.reverse()
        let world = try await renderer.prepareIsolation([packet])
        let worldReverse = try await renderer.prepareIsolation([reversed])
        let views: [(String, SIMD3<Float>)] = [
            ("front", .init(0.5, 0.3, -1)), ("back", .init(-0.5, 0.3, 1)), ("above", .init(0.2, 1, 0.3)), ("below", .init(0.2, -1, 0.3)),
            ("grazing", .init(1, 0.01, 0.01)),
        ]
        for (name, direction) in views {
            let eye = model.center + simd_normalize(direction) * 3.5
            let frame = ModelFrame(texture: target, eye: eye, center: model.center, aspect: 4 / 3, animatedTextures: false)
            let ready = try await renderer.prepareModel(model)
            let card = await modelPixels(renderer, model: ready, frame)
            let reversedModel = try await renderer.prepareModel(reverse)
            let cardReverse = await modelPixels(renderer, model: reversedModel, frame)
            XCTAssertLessThanOrEqual(changed(card, cardReverse), 4, "Pot card \(name)")
            var scene = self.frame(
                target, terrain: world, eye: SIMD3<Double>(eye) + SIMD3(repeating: 8), center: SIMD3<Double>(model.center) + SIMD3(repeating: 8), origin: 8)
            let image = await pixels(renderer, scene)
            scene.isolatedTerrain = worldReverse
            let imageReverse = await pixels(renderer, scene)
            XCTAssertLessThanOrEqual(changed(image, imageReverse), 4, "Pot world \(name)")
            try save(card, target: target, name: "surface-c-pot-card-" + name)
            try save(image, target: target, name: "surface-c-pot-world-" + name)
        }
        await renderer.finish()
    }

    func testOpaqueFrameAlphaSurvivesGridAndHoverSelectionSequences() async throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try texture(device)
        for kind in ["ender_dragon", "cow"] {
            let entity = try XCTUnwrap(
                WorldEntity.read(
                    .list(
                        type: 10,
                        [
                            .compound([
                                "id": .string("minecraft:" + kind),
                                "Pos": .list(type: 6, [.double(8), .double(8), .double(8)]),
                            ])
                        ])
                ).first)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            let model = try SelectionModel.build(mesh, materials: materials)
            let shape = try XCTUnwrap(EntityShape.build(mesh, origin: .init(repeating: 8)))
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let packet = try ObjectMesher(library: library, materials: materials).attach(
                to: .init(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 32, sourceFingerprint: 0, approximateStates: []),
                column: column)
            let terrain = try await renderer.prepareIsolation([packet])
            let center = SIMD3<Double>(model.center) + SIMD3(repeating: 8)
            let eye = center + SIMD3<Double>(simd_normalize(SIMD3<Float>(0.6, 0.35, -1)) * model.radius * 3.5)
            let camera = CameraSnapshot(position: eye, forward: SIMD3<Float>(simd_normalize(center - eye)), aspect: 4 / 3, inputAt: nil)
            var frame = DrawableFrame(texture: target, camera: camera)
            frame.isolation = BlockSelection(.init(x: -32, y: -24, z: -32), .init(x: 48, y: 48, z: 48))
            frame.isolatedTerrain = terrain
            frame.guides = GuideLines(
                chunks: true, sections: false, height: -24...48, buildPlane: .init(.init(x: -32, y: 8, z: -32), .init(x: 48, y: 8, z: 48)), planeY: 8)
            frame.view.savedLighting = false
            frame.view.distanceFog = false
            frame.view.animatedTextures = false
            frame.time = 0
            var baseline: [UInt8] = []
            for (index, selected) in ([nil, false, true, nil] as [Bool?]).enumerated() {
                frame.auras = selected.map { [EntityAura(shape: shape, selected: $0)] } ?? []
                let image = await pixels(renderer, frame)
                XCTAssertTrue(stride(from: 3, to: image.count, by: 4).allSatisfy { image[$0] == 255 }, "Opaque alpha \(kind) / \(index)")
                if index == 0 {
                    baseline = image
                } else if index == 3 {
                    XCTAssertEqual(changed(baseline, image), 0, "Removing aura restores \(kind)")
                } else {
                    XCTAssertGreaterThan(changed(baseline, image), 10, "Visible aura \(kind)")
                }
                try save(image, target: target, name: "surface-c-alpha-\(kind)-\(index)")
            }
        }
        await renderer.finish()
    }

    private func changed(_ first: [UInt8], _ second: [UInt8]) -> Int {
        stride(from: 0, to: first.count, by: 4).filter { index in (0..<3).contains { abs(Int(first[index + $0]) - Int(second[index + $0])) > 8 } }.count
    }

    private func packets(_ a: String, _ b: String, origin: Int, materials: MaterialLibrary) throws -> [TerrainPacket] {
        let first = try BlockCatalog.resolve("minecraft:" + a)
        let second = try BlockCatalog.resolve("minecraft:" + b)
        let palette = first == second ? [first] : [first, second]
        let value = BlockClipboard(dataVersion: 3955, size: .init(2, 1, 1), palette: palette, indices: [0, first == second ? 0 : 1], objects: [])
        let columns = try ClipboardColumns.build(value, at: .init(x: origin, y: 8, z: 8))
        return columns.keys.sorted().map { address in
            TerrainMesher.build(columns[address]!, neighbors: columns.filter { $0.key != address }, materials: materials, merge: false)
        }
    }

    private func frame(_ target: any MTLTexture, terrain: IsolatedTerrain, eye: SIMD3<Double>, center: SIMD3<Double>, origin: Int, forward: SIMD3<Float>? = nil)
        -> DrawableFrame
    {
        let camera = CameraSnapshot(position: eye, forward: forward ?? SIMD3<Float>(simd_normalize(center - eye)), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: target, camera: camera)
        frame.isolation = BlockSelection(.init(x: origin - 1, y: 6, z: 6), .init(x: origin + 3, y: 11, z: 11))
        frame.isolatedTerrain = terrain
        frame.time = 0
        frame.view.savedLighting = false
        frame.view.distanceFog = false
        frame.view.animatedTextures = false
        frame.view.faceShading = false
        frame.view.ambientOcclusion = false
        return frame
    }

    private func texture(_ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 320, height: 240, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        return read(frame.texture)
    }

    private func modelPixels(_ renderer: MetalRenderer, model: RenderModel, _ frame: ModelFrame) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task { await renderer.drawModel(frame, model: model, onFailure: { XCTFail($0) }) { done.resume() } }
        }
        return read(frame.texture)
    }

    private func isVisible(_ pixels: [UInt8], _ target: any MTLTexture) -> Bool {
        let center = (target.width / 2 + target.height / 2 * target.width) * 4
        return (0..<3).contains { abs(Int(pixels[center + $0]) - Int(pixels[$0])) > 8 }
    }

    private func read(_ texture: any MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private func save(_ bytes: [UInt8], target: any MTLTexture, name: String) throws {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["STRUCTURA_INTERFACE_SNAPSHOTS"] ?? environment["TEST_RUNNER_STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        var rgba = bytes
        for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
        try ExportImages.png(rgba, width: target.width, height: target.height).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
