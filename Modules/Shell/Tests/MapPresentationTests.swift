import Assets
import Combine
import Document
import Editing
import Formats
import Maps
import MapsCore
import Meshing
import Observation
import PixelUI
import Streaming
import SwiftUI
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapPresentationTests: XCTestCase {
    func testMapCoordinateMotionDoesNotInvalidateTheMarkerPresentation() {
        let pointer = MapCanvasPointer()
        let updates = Mutex(0)
        withObservationTracking {
            _ = pointer.entity(in: [])
        } onChange: {
            updates.withLock { $0 += 1 }
        }
        for x in 0..<100 {
            let point = CGPoint(x: x, y: 20)
            pointer.readout(at: point)
            pointer.moveMarker(to: point, target: nil)
        }
        XCTAssertEqual(pointer.coordinatePoint, CGPoint(x: 99, y: 20))
        XCTAssertEqual(updates.withLock { $0 }, 0)
    }

    func testCursorCoordinatesFollowReadyDepthAndRejectUnknownOrStaleFramesInEveryProjection() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        session.maps.shown = true
        session.maps.mode = .projection
        let size = CGSize(width: 320, height: 180)
        for projection in OrthographicProjection.allCases {
            let geometry = MapGeometry(
                bounds: .init(.init(x: -7, y: -5, z: -3), .init(x: -6, y: -4, z: -2)), projection: projection, mode: .projection, plane: 0)
            let frame = MapFrame(
                origin: .init(x: -1, z: -1), width: 2, pixels: Data(repeating: 255, count: 16), loaded: 1, total: 1,
                geometry: geometry, depths: [1, 1, 1, 1], known: Data(repeating: 255, count: 4), documentRevision: 0)
            let expected = geometry.position(x: 1, y: 0, depth: 1)
            let unit = frame.coordinates(expected)
            let point = CGPoint(x: unit.x * size.width, y: unit.y * size.height)
            let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: projection, usesMetal: false)
            XCTAssertEqual(canvas.cursorCoordinates(at: point, size: size, region: frame.region), expected, projection.rawValue)
            var unknown = frame
            unknown.known = Data(count: 4)
            var stale = frame
            stale.documentRevision = 1
            var approximate = frame
            approximate.isApproximate = true
            var transparent = frame
            transparent.pixels = Data(count: 16)
            var future = frame
            future.revision = 1
            for rejected in [unknown, stale, approximate, transparent, future] {
                let canvas = MapCanvas(session: session, frame: rejected, image: nil, projection: projection, usesMetal: false)
                XCTAssertNil(canvas.cursorCoordinates(at: point, size: size, region: frame.region), projection.rawValue)
            }
            let unknownCanvas = MapCanvas(session: session, frame: unknown, image: nil, projection: projection, usesMetal: false)
            XCTAssertEqual(unknownCanvas.cursorReadout(at: point, size: size, region: frame.region), projection.depthAxis == 1 ? nil : "No map data here")
            var empty = frame
            empty.depths = [-1, -1, -1, -1]
            let emptyCanvas = MapCanvas(session: session, frame: empty, image: nil, projection: projection, usesMetal: false)
            XCTAssertNil(emptyCanvas.cursorReadout(at: point, size: size, region: frame.region))
            XCTAssertNil(canvas.cursorCoordinates(at: CGPoint(x: size.width, y: 0), size: size, region: frame.region))
        }
        await session.shutdown()
    }

    func testLocalZoomKeepsBroadCoverageAndItsAnchorWithoutShrinkingKnownTerrainToAPoint() {
        let geometry = MapGeometry(bounds: .init(.init(x: 0, y: -64, z: 0), .init(x: 1023, y: 319, z: 1023)), projection: .top, mode: .surface, plane: 0)
        let frame = MapFrame(
            origin: .init(x: 0, z: 0), width: 1024, pixels: Data(), loaded: 1, total: 1, geometry: geometry,
            coverage: [.init(x: 100, y: 200, width: 128, height: 128), .init(x: 228, y: 200, width: 128, height: 128)])
        XCTAssertEqual(MapInteraction.boundedSpan(128, extent: 1024), 128)
        XCTAssertEqual(MapInteraction.boundedSpan(.infinity, extent: 1024), 1024)
        XCTAssertEqual(MapInteraction.boundedSpan(1e9, extent: 1024, mini: true), 1024)
        XCTAssertEqual(MapInteraction.boundedSpan(0.01, extent: 1024), 4)
        let maps = MapSession()
        maps.shown = true
        let size = CGSize(width: 640, height: 400)
        let anchor = SIMD2(0.15, 0.85)
        let before = maps.region(.top, size: size).position(anchor)
        maps.scroll(.zoom(1e-9), size: size, projection: .top, anchor: anchor, frame: frame)
        let after = maps.region(.top, size: size)
        XCTAssertEqual(maps.region(.top).span, 1024, accuracy: 1e-9)
        XCTAssertEqual(after.position(anchor).x, before.x, accuracy: 1e-8)
        XCTAssertEqual(after.position(anchor).z, before.z, accuracy: 1e-8)
        maps.shown = false
        maps.navigateMini(.zoom(1e-9), at: .zero, projection: .top, size: size, anchor: anchor, frame: frame)
        XCTAssertEqual(maps.miniRegion(at: .zero, projection: .top, size: size, frame: frame).span, 1024)
    }

    func testEveryVisibleDotGetsAWhiteTitleAndNamesCanHideAllTitlesWithoutChangingTheFrame() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        session.maps.shown = true
        session.maps.radius = 1.5
        session.maps.pinnedCenter = SIMD3(32, 0, 32)
        session.maps.creatures = .dots
        let titles = ["Rabbit", "Villager", "ExampleUser", "Chest Minecart"]
        let markers = titles.enumerated().map { MapEntity(name: $0.element, position: .init(x: 16, y: 13, z: 12 + $0.offset * 12)) }
        let geometry = MapGeometry(bounds: .init(.zero, .init(x: 63, y: 95, z: 63)), projection: .top, mode: .surface, plane: 0)
        let frame = MapFrame(origin: .init(x: 0, z: 0), width: 64, pixels: Data(count: 64 * 64 * 4), loaded: 1, total: 1, geometry: geometry, entities: markers)
        let host = NSHostingView(
            rootView: MapCanvas(session: session, frame: frame, image: nil, projection: .top, usesMetal: false).frame(width: 320, height: 320))
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 320)
        func image(_ name: String) async throws -> NSBitmapImageRep {
            await waitForLayout(host)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
            }
            return bitmap
        }
        let visible = try await image("map-short-names")
        let region = session.maps.region(.top)
        session.maps.names = false
        let hidden = try await image("map-names-hidden")
        XCTAssertNotEqual(
            visible.bitmapData.map { Data(bytes: $0, count: visible.bytesPerRow * visible.pixelsHigh) },
            hidden.bitmapData.map { Data(bytes: $0, count: hidden.bytesPerRow * hidden.pixelsHigh) })
        let scale = Double(visible.pixelsWide) / 320
        for marker in markers {
            let point = region.coordinates(marker.position.vector)
            var white = 0
            var black = 0
            var total = 0
            for y in Int((point.y * 320 - 36) * scale)..<Int((point.y * 320 - 16) * scale) {
                for x in Int(4 * scale)..<Int(200 * scale) {
                    guard let a = visible.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), let b = hidden.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                    else { continue }
                    if min(a.redComponent, a.greenComponent, a.blueComponent) > 0.94, min(b.redComponent, b.greenComponent, b.blueComponent) < 0.94 {
                        white += 1
                    }
                    if max(a.redComponent, a.greenComponent, a.blueComponent) < 0.1 { black += 1 }
                    total += 1
                }
            }
            XCTAssertGreaterThan(white, 10, marker.name)
            XCTAssertLessThan(black, total / 3, marker.name)
        }
        XCTAssertEqual(frame.entities.map(\.name), titles)
        await session.shutdown()
    }

    func testCameraAndOverlaySettingsUpdateAnExistingMapWithoutTimer() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        let host = NSHostingView(
            rootView: MapCanvas(session: session, frame: nil, image: nil, projection: .top, usesMetal: false).frame(width: 256, height: 256))
        host.frame = CGRect(x: 0, y: 0, width: 256, height: 256)
        func image() async throws -> Data {
            await waitForLayout(host)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        let initial = try await image()
        session.maps.chunkGrid = true
        let gridded = try await image()
        XCTAssertNotEqual(gridded, initial)
        session.maps.chunkGrid = false
        let restored = try await image()
        XCTAssertEqual(restored, initial)
        session.maps.marker = BlockPosition(x: 12, y: 100, z: 6)
        let marked = try await image()
        XCTAssertNotEqual(marked, initial)
        session.camera.align(to: .x, time: 1)
        let turned = try await image()
        XCTAssertNotEqual(turned, marked)
        session.camera.inputAt = 2
        session.camera.speed *= 2
        let unchanged = try await image()
        XCTAssertEqual(unchanged, turned)
        await session.shutdown()
    }

    func testCursorReadoutStaysInTheLowerRightCornerOfTheMap() throws {
        for size in [CGSize(width: 320, height: 200), CGSize(width: 160, height: 64)] {
            let rect = try XCTUnwrap(MapCursorReadout.rect(in: size))
            XCTAssertEqual(rect.maxX, size.width - 4)
            XCTAssertEqual(rect.maxY, size.height - 4)
            XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4).contains(rect))
        }
        XCTAssertNil(MapCursorReadout.rect(in: CGSize(width: 320, height: 20)))
    }

    func testAnAlreadyOpenMapDisplaysArrivingTerrainAtLocalAndOverviewZoom() async throws {
        let fixture = try OpenMapFixture()
        defer { fixture.removeTemporaryWorld() }
        for radius in [1.0, 32.0, 1_051_118.283295001] {
            try await fixture.show(radius: radius)
        }
    }

    func testSelectionUsesItsPermanentAreaAndKeepsAllThreeMapsOnTheRight() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound([
            "Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(70), "SpawnZ": .int(8)])
        ])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 160, count: 1024))], layers: ["stone": 0])
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--diagnostics", "off", "--logs", world.appendingPathComponent("logs").path]))
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        editing.projections.mode = .model
        session.choosePointerTool(.select)
        XCTAssertTrue(session.maps.crossSections.allSatisfy(\.projects))
        let host = NSHostingView(
            rootView: WorkspaceView(session: session)
                .font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()))
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 1200, height: 704)
        let window = NSWindow(contentRect: host.bounds, styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        await waitForLayout(host, when: { self.descendants(host).filter { $0 is MapScrollInput.Control }.count == 3 })
        window.setContentSize(CGSize(width: 1200, height: 704))
        await waitForLayout(host)
        XCTAssertFalse(window.isVisible)
        _ = try await terrainPixels(in: host)
        let before = descendants(host).filter { $0 is MapScrollInput.Control }.map { host.convert($0.bounds, from: $0) }
        XCTAssertEqual(before.count, 3)
        let split = try XCTUnwrap(descendants(host).compactMap { $0 as? NSSplitView }.first)
        let controller = try XCTUnwrap(split.delegate as? WorkspaceSplitController)
        let panelBounds = host.convert(controller.panelHost.view.bounds, from: controller.panelHost.view)
        XCTAssertTrue(before.allSatisfy { panelBounds.contains($0) })
        let scene = try XCTUnwrap(descendants(host).first { $0 is MetalViewport })
        let sceneBounds = host.convert(scene.bounds, from: scene)
        XCTAssertEqual(sceneBounds, host.convert(controller.contentHost.view.bounds, from: controller.contentHost.view))
        XCTAssertLessThanOrEqual(sceneBounds.maxX, panelBounds.minX)
        XCTAssertEqual(sceneBounds.width + panelBounds.width + split.dividerThickness, host.bounds.width, accuracy: 0.5)
        session.camera.position = SIMD3(8, 70, 8)
        session.updateMap(force: true)
        await session.maps.waitUntilIdle()
        editing.choose(BlockPosition(x: 1, y: 1, z: 1), extending: false)
        await editing.waitForSelection()
        _ = try await terrainPixels(in: host)
        await editing.projections.waitUntilIdle()
        await waitForLayout(
            host,
            when: { self.descendants(host).contains { $0 is SelectionModelCanvas } && session.sceneOverlayFrames["overlay.selection.model"] != nil })
        _ = try await terrainPixels(in: host, name: "selection-in-sidebar")
        let model = try XCTUnwrap(descendants(host).first { $0 is SelectionModelCanvas })
        let modelBounds = host.convert(model.bounds, from: model)
        XCTAssertLessThanOrEqual(modelBounds.maxX, sceneBounds.maxX)
        XCTAssertGreaterThanOrEqual(modelBounds.minX, sceneBounds.minX)
        let layout = try XCTUnwrap(session.sceneOverlayFrames["overlay.selection.model"])
        XCTAssertEqual(modelBounds.minX, sceneBounds.minX + layout.minX, accuracy: 0.5)
        XCTAssertEqual(modelBounds.width, layout.width, accuracy: 0.5)
        let maps = descendants(host).filter { $0 is MapScrollInput.Control }
        XCTAssertEqual(maps.count, 3)
        XCTAssertEqual(maps.map { host.convert($0.bounds, from: $0) }, before)
        _ = try await terrainPixels(in: host, name: "map-restored-after-preview")
        XCTAssertEqual(descendants(host).filter { $0 is MapScrollInput.Control }.count, 3)
        session.camera.position = SIMD3(2, 70, 3)
        session.updateMap(force: true)
        await session.maps.waitUntilIdle()
        XCTAssertEqual(session.maps.crossSections.map { $0.frame?.geometry?.mode }, [.projection, .projection])
        XCTAssertEqual(session.maps.crossSections.map { $0.frame?.geometry?.plane }, [3, 2])
        for plane in session.maps.crossSections {
            let region = session.maps.miniRegion(
                at: session.camera.position, projection: plane.projection,
                size: CGSize(width: panelBounds.width, height: WorkspaceMapLayout(height: panelBounds.height, width: panelBounds.width).slice),
                frame: plane.frame)
            session.maps.projectCrossSection(plane.projection, enabled: false, region: region)
        }
        await session.maps.waitUntilIdle()
        XCTAssertEqual(session.maps.crossSections.map { $0.frame?.geometry?.mode }, [.slice, .slice])
        XCTAssertEqual(session.maps.crossSections.map { $0.frame?.geometry?.plane }, [3, 2])
        _ = try await terrainPixels(in: host)
        XCTAssertEqual(descendants(host).filter { $0 is MapScrollInput.Control }.count, 3)
        editing.clear()
        _ = try await terrainPixels(in: host)
        XCTAssertEqual(host.convert(scene.bounds, from: scene), sceneBounds)
        XCTAssertFalse(window.isVisible)
        await session.shutdown()
    }

    func testFlyingPastTheReadySliceKeepsItsEdgesCoveredUntilReplacement() {
        for projection in [OrthographicProjection.north, .east] {
            let geometry = LocalMapGeometry.plane(at: SIMD3(8, 80, 8), height: .overworld, projection: projection)
            for offset in [-1000.0, 0, 1000] {
                var camera = SIMD3<Double>(8, 500, 8)
                camera[projection.horizontalAxis] += offset
                let region = MapPlaneSession.region(at: camera, height: .overworld, projection: projection, readyBounds: geometry.bounds)
                let left = region.position(.zero)[projection.horizontalAxis]
                let right = region.position(SIMD2(repeating: 1))[projection.horizontalAxis]
                XCTAssertGreaterThanOrEqual(left, geometry.bounds.lower.vector[projection.horizontalAxis])
                XCTAssertLessThanOrEqual(right, geometry.bounds.upper.vector[projection.horizontalAxis] + 1)
                XCTAssertEqual(region.height, 192)
            }
        }
    }

    func testCrossSectionsPublishOnlyCompleteReplacements() async throws {
        let fixture = try SliceReplacementFixture()
        defer { try? FileManager.default.removeItem(at: fixture.world) }
        try await fixture.preload()
        fixture.start(x: 8, z: 8)
        await fixture.plane.waitUntilIdle()
        fixture.verifyPlane(8)
        fixture.start(x: 24, z: 9)
        await fixture.plane.waitUntilIdle()
        fixture.verifyPlane(9)
        fixture.verifyCompletePublications()
        await fixture.plane.retire().value
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

}

@MainActor private func terrainPixels<V: View>(in host: NSHostingView<V>, name: String? = nil) async throws -> Int {
    await waitForLayout(host)
    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    if let name, let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
    var count = 0
    for y in stride(from: 160, to: bitmap.pixelsHigh - 40, by: 2) {
        for x in stride(from: 20, to: bitmap.pixelsWide - 20, by: 2) {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            if color.greenComponent > color.redComponent * 1.15, color.greenComponent > color.blueComponent * 1.25 { count += 1 }
        }
    }
    return count
}

@MainActor private final class OpenMapFixture {
    let world: URL
    let store: WorldStore
    let document: WorldDocument
    let materials: MaterialLibrary
    let temporary: Bool
    var session: DocumentSession?
    var host: NSHostingView<AnyView>?

    init() throws {
        let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_LATENCY_WORLD"]
        temporary = path == nil
        world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        let store = WorldStore(world: world)
        self.store = store
        document = WorldDocument(world: world) { try await store.documentSource($0) }
        let texture = TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(40), 160, 80, 255] })
        materials = try temporary ? MaterialLibrary(textures: [texture], layers: ["stone": 0]) : TestResources.materials()
    }

    func removeTemporaryWorld() {
        if temporary { try? FileManager.default.removeItem(at: world) }
    }

    func show(radius: Double) async throws {
        session = DocumentSession(options: try LaunchOptions([]))
        let session = try XCTUnwrap(session)
        await session.maps.connect(store: store, materials: materials, height: .overworld, document: document, bounds: nil)
        try await openBeforeDelivery(radius: radius)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        session.updateMap(force: true)
        await session.maps.waitUntilIdle()
        await session.maps.waitUntilIdle()
        await session.maps.waitUntilIdle()
        await waitForLayout(try XCTUnwrap(host))
        try await verifyDeliveryAndZoom(radius: radius)
        session.maps.radius = 1
        session.maps.centerOnCamera()
        await session.maps.waitUntilIdle()
        let pixels = try await terrainPixels(in: makeHost(session))
        XCTAssertGreaterThan(pixels, 8, "Returning to a close view must keep the prepared map")
        await session.maps.retire().value
        host = nil
        self.session = nil
    }

    private func openBeforeDelivery(radius: Double) async throws {
        let session = try XCTUnwrap(session)
        session.maps.shown = true
        session.maps.radius = radius
        session.camera.position = temporary ? SIMD3(8, 124, 8) : SIMD3(-188, 124, 190)
        host = makeHost(session)
        let pixels = try await terrainPixels(in: XCTUnwrap(host))
        XCTAssertLessThanOrEqual(pixels, 8)
    }

    private func verifyDeliveryAndZoom(radius: Double) async throws {
        let session = try XCTUnwrap(session)
        if temporary {
            XCTAssertEqual(session.maps.region(.top).span, min((radius * 2 + 1) * 16, LocalMapGeometry.span), accuracy: 1e-9)
        } else {
            XCTAssertLessThanOrEqual(session.maps.region(.top).span, (radius * 2 + 1) * 16)
        }
        XCTAssertNil(session.maps.status(.top), "A calm map repeats nothing from its controls")
        if radius <= 32 {
            let pixels = try await terrainPixels(in: XCTUnwrap(host), name: "map-restored-\(Int(radius))")
            XCTAssertGreaterThan(pixels, 8, "Already open M must display the delivered image")
        } else {
            XCTAssertFalse(try XCTUnwrap(session.maps.frame).coverage.isEmpty)
        }
        let anchor = SIMD2(0.3, 0.7)
        let beforeZoom = session.maps.region(.top).position(anchor)
        session.maps.zoom(2, anchor: anchor)
        for axis in 0..<3 { XCTAssertEqual(session.maps.region(.top).position(anchor)[axis], beforeZoom[axis], accuracy: 1e-7) }
        session.maps.zoom(0.00001, anchor: anchor)
        XCTAssertGreaterThanOrEqual(session.maps.region(.top).span, 128)
        XCTAssertLessThanOrEqual(session.maps.region(.top).span, Double(LocalMapGeometry.span) * 2)
        for axis in 0..<3 {
            XCTAssertEqual(
                session.maps.region(.top).position(anchor)[axis], beforeZoom[axis], accuracy: max(1e-6, session.maps.region(.top).span * Double.ulpOfOne * 4))
        }
    }

    private func makeHost(_ session: DocumentSession) -> NSHostingView<AnyView> {
        let host = NSHostingView(
            rootView: AnyView(
                MapWorkspace(session: session, usesMetal: false).frame(width: 800, height: 640)
                    .font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle())))
        host.frame = CGRect(x: 0, y: 0, width: 800, height: 640)
        return host
    }
}

@MainActor private final class SliceReplacementFixture {
    let world: URL
    let store: WorldStore
    let document: WorldDocument
    let plane = MapPlaneSession(.north)
    var received: [MapFrame] = []
    var observation: AnyCancellable?

    init() throws {
        world = try makeTestWorld()
        let store = WorldStore(world: world)
        self.store = store
        document = WorldDocument(world: world) { try await store.documentSource($0) }
        plane.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document)
        observation = plane.$content.compactMap { $0?.frame }.sink { [weak self] in self?.received.append($0) }
    }

    func preload() async throws {
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
    }

    func start(x: Double, z: Double) {
        plane.update(LocalMapGeometry.plane(at: SIMD3(x, 80, z), height: .overworld, projection: .north), force: true)
    }

    func verifyPlane(_ z: Int) {
        XCTAssertEqual(plane.frame?.geometry?.plane, z)
        XCTAssertNotNil(plane.image)
    }

    func verifyCompletePublications() {
        XCTAssertGreaterThanOrEqual(received.count, 2)
        XCTAssertTrue(received.allSatisfy(\.isComplete), "Do not replace the last complete slice with partial terrain")
        observation?.cancel()
    }
}
