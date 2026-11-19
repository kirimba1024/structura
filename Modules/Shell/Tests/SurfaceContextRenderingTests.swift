import Assets
import Document
import Formats
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class SurfaceContextRenderingTests: XCTestCase {
    func testGradientNeighborsMatchFinalTerrainAcrossAcceptancePartialInstallationAndHistory() async throws {
        let materials = try TestResources.java1211Materials()
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let log = BlockState(name: "minecraft:birch_log", properties: ["axis": "y"])
        for face in [1, 3] {
            let point = face == 3 ? BlockPosition(x: -1, y: 15, z: -1) : BlockPosition(x: 15, y: 15, z: 15)
            let diagonal = point + SIMD3(1, 1, 1)
            for erasing in [false, true] {
                let originals = MeshColumnsFixture.columns(erasing ? [point: stone, diagonal: log] : [point: stone], around: point) {
                    $0 == diagonal ? 0 : 0xf0
                }
                let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/surface-light-" + UUID().uuidString)) {
                    originals[$0].map { DocumentSource(column: $0, digest: Data([1])) }
                }
                let edit = RegionEdit(selection: BlockSelection(diagonal, diagonal), state: erasing ? .air : log)
                let prepared = try await document.prepareEdit([edit], label: erasing ? "Erase" : "Paint", context: Set(originals.keys))
                for address in originals.keys { XCTAssertEqual(prepared.after[address]?.light, originals[address]?.light) }
                let after = prepared.after
                let packets = try await Task.detached {
                    let beforePackets = try originals.keys.sorted().map {
                        TerrainMesher.build(try XCTUnwrap(originals[$0]), neighbors: originals, materials: materials)
                    }
                    let afterPackets = try after.keys.sorted().map { TerrainMesher.build(try XCTUnwrap(after[$0]), neighbors: after, materials: materials) }
                    return (beforePackets, afterPackets)
                }.value
                let geometry = try await Task.detached {
                    var result = try EditPreview.geometry(try EditPreview.groups([edit]), before: prepared.before, after: prepared.after, materials: materials)
                        .destinationOnly()
                    result.remeshColumns = prepared.edit.remeshColumns
                    return result
                }.value
                let gpu = try SurfaceRenderFixture(materials: materials)
                let renderer = gpu.renderer
                let reference = try MetalRenderer(device: gpu.texture.device, materials: materials, openedAt: 0)
                _ = await renderer.retain(Set(originals.keys), revision: 1)
                _ = await reference.retain(Set(originals.keys), revision: 1)
                _ = try await renderer.install(packets.0, documentRevision: 0)
                _ = try await reference.install(packets.1, documentRevision: 1)
                let camera = gpu.camera(point: point, face: face)
                var initial: [[UInt8]] = []
                var expected: [[UInt8]] = []
                for path in [false, true] {
                    initial.append(await gpu.pixels(camera: camera, reference: path))
                    expected.append(await gpu.pixels(renderer: reference, camera: camera, reference: path))
                    XCTAssertGreaterThan(gpu.difference(initial.last ?? [], expected.last ?? []), 8)
                }
                let readyPreview = try await renderer.preparePreview(geometry)
                let preview = try XCTUnwrap(readyPreview)
                for (index, path) in [false, true].enumerated() {
                    let image = await gpu.pixels(camera: camera, reference: path, preview: preview)
                    XCTAssertEqual(gpu.difference(image, expected[index]), 0, "Preview face=\(face) erase=\(erasing) reference=\(path)")
                }
                let applied = try await document.apply(prepared.edit, id: UUID())
                let change = try XCTUnwrap(applied)
                await renderer.invalidate(change.affected, documentRevision: change.revision)
                await renderer.commitPreview(preview, revision: change.revision, addresses: change.affected, erasing: erasing)
                for (index, path) in [false, true].enumerated() {
                    let image = await gpu.pixels(camera: camera, reference: path)
                    XCTAssertEqual(gpu.difference(image, expected[index]), 0, "Accepted face=\(face) erase=\(erasing)")
                }
                let partial = packets.1.filter { $0.address == diagonal.column }
                _ = try await renderer.install(partial, documentRevision: change.revision)
                let waiting = await renderer.pendingPreviewBounds
                XCTAssertFalse(waiting.isEmpty)
                for (index, path) in [false, true].enumerated() {
                    let image = await gpu.pixels(camera: camera, reference: path)
                    XCTAssertEqual(gpu.difference(image, expected[index]), 0, "Partial face=\(face) erase=\(erasing)")
                }
                _ = try await renderer.install(packets.1, documentRevision: change.revision)
                let ready = await renderer.pendingPreviewBounds
                XCTAssertTrue(ready.isEmpty)
                for (index, path) in [false, true].enumerated() {
                    let image = await gpu.pixels(camera: camera, reference: path)
                    XCTAssertEqual(gpu.difference(image, expected[index]), 0, "Installed face=\(face) erase=\(erasing)")
                }
                let undo = try await document.undo(id: UUID())
                await renderer.invalidate(undo.affected, documentRevision: undo.revision)
                _ = try await renderer.install(packets.0, documentRevision: undo.revision)
                for (index, path) in [false, true].enumerated() {
                    let image = await gpu.pixels(camera: camera, reference: path)
                    XCTAssertEqual(gpu.difference(image, initial[index]), 0, "Undo face=\(face) erase=\(erasing)")
                }
                let redo = try await document.redo(id: UUID())
                await renderer.invalidate(redo.affected, documentRevision: redo.revision)
                _ = try await renderer.install(packets.1, documentRevision: redo.revision)
                for (index, path) in [false, true].enumerated() {
                    let image = await gpu.pixels(camera: camera, reference: path)
                    XCTAssertEqual(gpu.difference(image, expected[index]), 0, "Redo face=\(face) erase=\(erasing)")
                }
                let history = await document.history()
                XCTAssertEqual(history.cursor, 1)
                await renderer.finish()
                await reference.finish()
            }
        }
    }

    func testNativeReservoirHeightMatchesWorldPreviewAndIsolateWithAnIndependentCornerOracle() async throws {
        let materials = try TestResources.java1211Materials()
        let oracle = try NativeFluidOracle.load()
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let ice = BlockState(name: "minecraft:ice", properties: [:])
        let cases = [
            ("water", 0, glass, BlockPosition(x: 15, y: 15, z: 15)), ("water", 5, ice, BlockPosition(x: -1, y: -1, z: -1)),
            ("lava", 0, ice, BlockPosition(x: 15, y: 15, z: 15)), ("lava", 8, glass, BlockPosition(x: -1, y: -1, z: -1)),
        ]
        for (kind, level, wall, point) in cases {
            let row = try oracle.row(kind: kind, level: level, wall: wall)
            let fluid = BlockState(name: "minecraft:" + kind, properties: ["level": String(level)])
            var states = [point: fluid]
            for offset in [SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)] { states[point + offset] = wall }
            let columns = MeshColumnsFixture.columns(states, around: point) { _ in 0xf0 }
            let bounds = BlockSelection(point + SIMD3(-1, -1, -1), point + SIMD3(1, 1, 1))
            let prepared = try await Task.detached {
                let packets = try columns.keys.sorted().map { TerrainMesher.build(try XCTUnwrap(columns[$0]), neighbors: columns, materials: materials) }
                let expected = Self.replacingFluidShape(packets, at: point, corners: row.packed)
                let low: UInt32 = level == 5 ? 14 : 94
                let wrong = Self.replacingFluidShape(packets, at: point, corners: Array(repeating: low, count: 4))
                let preview = try PreviewBlocks.build(changed: [point], columns: columns, origin: point, materials: materials, check: {})
                let isolated = try IsolationMesher.prepare(
                    in: bounds, entity: nil, changes: Set(columns.keys), columns: columns, previous: columns, materials: materials, faceLimit: 10000)
                return (packets, expected, wrong, preview, isolated.packets)
            }.value
            let gpu = try SurfaceRenderFixture(materials: materials)
            let reference = try MetalRenderer(device: gpu.texture.device, materials: materials, openedAt: 0)
            _ = await gpu.renderer.retain(Set(columns.keys), revision: 1)
            _ = await reference.retain(Set(columns.keys), revision: 1)
            _ = try await gpu.renderer.install(prepared.0, documentRevision: 0)
            _ = try await reference.install(prepared.1, documentRevision: 0)
            let focus = point.vector + SIMD3(0.5, 0.75, 0.5)
            let eye = focus + SIMD3(0.75, 3.5, 4.25)
            let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 1, inputAt: nil, orthographicSpan: 4)
            let readyPreview = try await gpu.renderer.preparePreview(prepared.3)
            let preview = try XCTUnwrap(readyPreview)
            let isolated = try await gpu.renderer.prepareIsolation(prepared.4)
            for path in [false, true] {
                let expected = await gpu.pixels(renderer: reference, camera: camera, reference: path)
                let world = await gpu.pixels(camera: camera, reference: path)
                XCTAssertEqual(gpu.difference(world, expected), 0, "World \(kind) level=\(level)")
                let shown = await gpu.pixels(camera: camera, reference: path, preview: preview)
                XCTAssertEqual(gpu.difference(shown, expected), 0, "Preview \(kind) level=\(level)")
                let isolate = await gpu.pixels(camera: camera, reference: path, isolation: bounds, isolated: isolated)
                XCTAssertEqual(gpu.difference(isolate, expected), 0, "Isolate \(kind) level=\(level)")
            }
            _ = try await reference.install(prepared.2, documentRevision: 1)
            let wrong = await gpu.pixels(renderer: reference, camera: camera, reference: false)
            let actual = await gpu.pixels(camera: camera, reference: false)
            XCTAssertGreaterThan(gpu.difference(actual, wrong), 0, "The native corner-height difference must be visible")
            await gpu.renderer.finish()
            await reference.finish()
        }
    }

    nonisolated private static func replacingFluidShape(_ packets: [TerrainPacket], at point: BlockPosition, corners: [UInt32]) -> [TerrainPacket] {
        let shape = UInt32(RenderFluidShape) | corners.enumerated().reduce(UInt32(0)) { $0 | $1.element << ($1.offset * 7) }
        return packets.map { packet in
            func replace(_ quad: TerrainQuad) -> TerrainQuad {
                guard packet.address == point.column, Int(RenderPositionX(quad.position)) == point.x & 15,
                    Int(RenderPositionY(quad.position)) == point.y, Int(RenderPositionZ(quad.position)) == point.z & 15,
                    quad.shape & UInt32(RenderFluidShape) != 0
                else { return quad }
                return TerrainQuad(position: quad.position, surface: quad.surface, tint: quad.tint, shape: shape, light: quad.savedLight)
            }
            var result = TerrainPacket(
                address: packet.address, opaque: packet.opaque.map(replace), translucent: packet.translucent.map(replace), minimumY: packet.minimumY,
                maximumY: packet.maximumY, sourceFingerprint: packet.sourceFingerprint, approximateStates: packet.approximateStates,
                objects: packet.objects, entityRanges: packet.entityRanges, overlays: packet.overlays.map(replace), issues: packet.issues)
            result.weather = packet.weather
            result.motions = packet.motions
            result.effects = packet.effects
            return result
        }
    }
}

@MainActor private final class SurfaceRenderFixture {
    let renderer: MetalRenderer
    let texture: any MTLTexture
    init(materials: MaterialLibrary) throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }
    func camera(point: BlockPosition, face: Int) -> CameraSnapshot {
        let focus = point.vector + SIMD3(repeating: 0.5)
        let eye = focus + (face == 3 ? SIMD3(0, 6, 0.125) : SIMD3(6, 0.125, 0.125))
        return CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 1, inputAt: nil, orthographicSpan: 4)
    }
    func pixels(
        renderer target: MetalRenderer? = nil, camera: CameraSnapshot, reference: Bool, preview: RenderPreview? = nil,
        isolation: BlockSelection? = nil, isolated: IsolatedTerrain? = nil
    ) async -> [UInt8] {
        let renderer = target ?? self.renderer
        var frame = DrawableFrame(texture: texture, camera: camera, preview: preview)
        frame.referenceTerrain = reference
        frame.isolation = isolation
        frame.isolatedTerrain = isolated
        frame.dimensionID = "minecraft:overworld"
        frame.time = 0
        frame.effectTime = 0
        frame.view.savedLighting = true
        frame.view.dayTime = 6000
        frame.view.animatedTextures = false
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        frame.view.distanceFog = false
        let submitted = frame
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(submitted) { _, error in done.resume(returning: error) } }
        }
        XCTAssertNil(error)
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return pixels
    }
    func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        XCTAssertEqual(a.count, b.count)
        return stride(from: 0, to: min(a.count, b.count), by: 4).reduce(0) { count, offset in
            count + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
        }
    }
}
