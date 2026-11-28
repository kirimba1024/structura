import Analysis
import Assets
import Maps
import MapsCore
import Meshing
import Metal
import Rendering
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class MapIsometricTests: XCTestCase {
    func testNavigationUsesThePresentedRegionWhileTheNextZoomIsPending() throws {
        let navigation = MapIsometricNavigation()
        let size = CGSize(width: 640, height: 480)
        let point = CGPoint(x: 512, y: 96)
        XCTAssertNil(navigation.ray(at: point, size: size))
        let original = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        navigation.presentedRegion = original
        let before = try XCTUnwrap(navigation.ray(at: point, size: size))
        let zoomed = original.zoomed(by: 0.25, at: SIMD2(repeating: 0.5))
        let pending = try XCTUnwrap(navigation.ray(at: point, size: size))
        XCTAssertEqual(pending.origin, before.origin)
        XCTAssertEqual(pending.direction, before.direction)
        navigation.presentedRegion = zoomed
        let ready = try XCTUnwrap(navigation.ray(at: point, size: size))
        let expected = IsometricMetalView.camera(zoomed).ray(x: 0.6, y: 0.6)
        XCTAssertNotEqual(ready.origin, before.origin)
        XCTAssertLessThan(simd_distance(ready.origin, expected.origin), 1e-9)
        XCTAssertEqual(ready.direction, expected.direction)
        XCTAssertNil(navigation.ray(at: CGPoint(x: size.width, y: 0), size: size))
    }

    func testDoubleClickPastTerrainBoundsSupersedesAnEarlierPendingTerrainRead() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 8, 8), floorHeight: 8)
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openMap(.top)
        session.maps.chooseMode(.isometric)
        await session.maps.waitUntilIdle()
        let camera = session.camera.position
        let selection = editing.selection
        let began = expectation(description: "Isometric column read began")
        let gate = BrushPathReadGate(began)
        let navigation = MapIsometricNavigation { maps, address in
            let column = await maps.cachedColumn(address)
            await gate.wait()
            return column
        }
        navigation.presentedRegion = IsometricMapRegion(center: SIMD3(2.5, 7.9, 2.5), span: 32, aspect: 1)
        let size = CGSize(width: 160, height: 160)
        let center = CGPoint(x: 80, y: 80)
        let miss = CGPoint(x: 150, y: 80)
        let bounds = try XCTUnwrap(session.maps.contents[.top]?.frame.geometry?.bounds)
        let outside = try XCTUnwrap(navigation.ray(at: miss, size: size))
        XCTAssertNil(outside.distance(to: bounds.lower.vector, bounds.upper.vector + 1))
        navigation.click(center, size: size, in: session, count: 2)
        await fulfillment(of: [began], timeout: 3)
        let waiting = expectation(description: "Waiting for the first Isometric point")
        let pending = Task {
            waiting.fulfill()
            await navigation.waitUntilIdle()
        }
        await fulfillment(of: [waiting], timeout: 3)
        navigation.click(miss, size: size, in: session, count: 2)
        await gate.release()
        await pending.value
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertTrue(session.maps.shown)

        navigation.click(center, size: size, in: session, count: 2)
        await navigation.waitUntilIdle()
        XCTAssertEqual(session.camera.position, SIMD3(2.5, 9, 2.5))
        await session.shutdown()
    }

    func testUnchangedMapDoesNotRequestAnotherDrawButNavigationAndTerrainStillRefresh() {
        let view = IsometricRedrawProbe()
        let region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        view.update(renderer: nil, region: region, entityKeys: nil, grid: false, revision: 0, progress: 0)
        view.requests = 0
        for _ in 0..<240 { view.update(renderer: nil, region: region, entityKeys: nil, grid: false, revision: 0, progress: 0) }
        XCTAssertEqual(view.requests, 0)
        let zoomed = region.zoomed(by: 2, at: SIMD2(0.5, 0.5))
        view.update(renderer: nil, region: zoomed, entityKeys: nil, grid: false, revision: 0, progress: 0)
        XCTAssertEqual(view.requests, 1)
        view.update(renderer: nil, region: zoomed, entityKeys: nil, grid: true, revision: 0, progress: 0)
        XCTAssertEqual(view.requests, 2)
        view.update(renderer: nil, region: zoomed, entityKeys: [], grid: true, revision: 0, progress: 0)
        XCTAssertEqual(view.requests, 3)
        view.update(renderer: nil, region: zoomed, entityKeys: [], grid: true, revision: 0, progress: 1)
        XCTAssertEqual(view.requests, 4)
        view.update(renderer: nil, region: zoomed, entityKeys: [], grid: true, revision: 1, progress: 1)
        XCTAssertEqual(view.requests, 5)
        view.mtkView(view, drawableSizeWillChange: CGSize(width: 640, height: 480))
        XCTAssertEqual(view.requests, 6)
    }

    func testSurfaceGridStaysOnTheWorldWhenTheEyeMovesAlongTheViewRay() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for x in 0..<2 {
            for z in 0..<2 {
                let address = ColumnAddress(x: x, z: z)
                columns[address] = ChunkColumn(
                    address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [stone], indices: Array(repeating: 0, count: 4096))],
                    sourceBytes: 0, fingerprint: 0)
            }
        }
        _ = await renderer.retain(Set(columns.keys), revision: 1)
        _ = try await renderer.install(columns.values.map { TerrainMesher.build($0, neighbors: columns, materials: materials) }, documentRevision: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 320, height: 240, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = IsometricMetalView.camera(IsometricMapRegion(center: SIMD3(16, 8, 16), span: 48, aspect: 4 / 3))
        func render(_ camera: CameraSnapshot, grid: Bool) async -> [UInt8] {
            var frame = DrawableFrame(texture: texture, camera: camera)
            frame.view.surfaceGrid = grid
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    await renderer.draw(frame) { _, error in
                        XCTAssertNil(error)
                        done.resume()
                    }
                }
            }
            var pixels = [UInt8](repeating: 0, count: 320 * 240 * 4)
            texture.getBytes(&pixels, bytesPerRow: 320 * 4, from: MTLRegionMake2D(0, 0, 320, 240), mipmapLevel: 0)
            return pixels
        }
        let plain = await render(camera, grid: false)
        let grid = await render(camera, grid: true)
        XCTAssertGreaterThan(zip(plain, grid).filter { $0 != $1 }.count, 100)
        let moved = CameraSnapshot(
            position: camera.position - SIMD3<Double>(camera.forward) * 128, forward: camera.forward, aspect: camera.aspect, inputAt: nil,
            orthographicSpan: camera.orthographicSpan)
        let shifted = await render(moved, grid: true)
        XCTAssertLessThanOrEqual(zip(grid, shifted).map { abs(Int($0) - Int($1)) }.max() ?? 0, 2)
        await renderer.finish()
    }

    func testZoomAnchorPanAndParallelRaysAgreeInEveryQuarterTurn() throws {
        let maps = MapSession()
        let size = CGSize(width: 960, height: 600)
        let anchor = SIMD2<Double>(0.2, 0.8)
        maps.update(position: SIMD3(-166, 80, 148), sideVisible: false)
        maps.shown = true
        maps.chooseMode(.isometric)
        for turn in 0..<4 {
            maps.isometricTurn = turn
            let before = maps.isometricRegion(size: size)
            maps.scroll(.zoom(1.2), size: size, projection: .top, anchor: anchor)
            let zoomed = maps.isometricRegion(size: size)
            XCTAssertLessThan(zoomed.span, before.span)
            for axis in 0..<3 { XCTAssertEqual(zoomed.position(anchor)[axis], before.position(anchor)[axis], accuracy: 1e-9) }
            maps.pan(CGSize(width: 96, height: 60), size: size)
            let panned = maps.isometricRegion(size: size)
            XCTAssertEqual(panned.center, zoomed.panned(SIMD2(0.1, 0.1)))
            let camera = IsometricMetalView.camera(panned)
            let a = camera.ray(x: -0.6, y: -0.6)
            let b = camera.ray(x: 0.8, y: 0.7)
            XCTAssertEqual(a.direction, b.direction)
            let projected = try XCTUnwrap(camera.project(panned.position(anchor)))
            XCTAssertEqual(Double(projected.x), anchor.x * 2 - 1, accuracy: 1e-5)
            XCTAssertEqual(Double(projected.y), 1 - anchor.y * 2, accuracy: 1e-5)
        }
        maps.shown = false
        maps.shown = true
        XCTAssertEqual(maps.mode, .isometric)
    }

    func testIsometricDrawUsesResidentTerrainWithoutPreparingAnotherMesh() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let address = ColumnAddress(x: 0, z: 0)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [stone], indices: Array(repeating: 0, count: 4096))], sourceBytes: 0,
            fingerprint: 0)
        _ = await renderer.retain([address], revision: 1)
        _ = try await renderer.install(TerrainMesher.build(column, neighbors: [:], materials: materials))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 320, height: 240, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        let view = IsometricMetalView()
        view.region = region
        let frame = try XCTUnwrap(view.sceneFrame(texture: texture))
        let rendered = expectation(description: "Isometric terrain rendered")
        await renderer.draw(frame) { _, error in
            XCTAssertNil(error)
            rendered.fulfill()
        }
        await fulfillment(of: [rendered], timeout: 5)
        var pixels = [UInt8](repeating: 0, count: 320 * 240 * 4)
        texture.getBytes(&pixels, bytesPerRow: 320 * 4, from: MTLRegionMake2D(0, 0, 320, 240), mipmapLevel: 0)
        let centerOffset = (160 + 120 * 320) * 4
        let center = Array(pixels[centerOffset..<centerOffset + 4])
        XCTAssertNotEqual(center, Array(pixels[0..<4]))
        var reference = DrawableFrame(texture: texture, camera: IsometricMetalView.camera(region))
        reference.view.animatedTextures = false
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(reference) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        var expected = [UInt8](repeating: 0, count: pixels.count)
        texture.getBytes(&expected, bytesPerRow: 320 * 4, from: MTLRegionMake2D(0, 0, 320, 240), mipmapLevel: 0)
        XCTAssertEqual(pixels, expected)
        if let path = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            var rgba = pixels
            for offset in stride(from: 0, to: pixels.count, by: 4) {
                rgba[offset] = pixels[offset + 2]
                rgba[offset + 2] = pixels[offset]
            }
            try ExportImages.png(rgba, width: 320, height: 240).write(to: URL(fileURLWithPath: path).appendingPathComponent("map-isometric.png"))
        }
        await renderer.finish()
    }
}

@MainActor private final class IsometricRedrawProbe: IsometricMetalView {
    var requests = 0
    override func setNeedsDisplay(_ invalidRect: NSRect) {
        requests += 1
        super.setNeedsDisplay(invalidRect)
    }
}
