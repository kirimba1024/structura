import XCTest
import SwiftUI
import Combine
@testable import Structura

@MainActor final class MapPresentationTests: XCTestCase {
    func testAnAlreadyOpenMapDisplaysArrivingTerrainAtLocalAndOverviewZoom() async throws {
        let fixture = try OpenMapFixture()
        defer { fixture.removeTemporaryWorld() }
        for radius in [1.0,32.0,1_051_118.283295001] {
            try await fixture.show(radius: radius)
        }
    }

    func testSelectionOpensTheLeftOverviewAndKeepsAllThreeMapsOnTheRight() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        let editing = EditingSession(document: document) { _ in }
        try await document.restore()
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: Array(repeating: 160,count: 1024))],layers: ["stone":0])
        editing.exportMaterials = materials
        editing.projections.mode = .model
        let session = EditorSession(options: try LaunchOptions([]))
        XCTAssertTrue(session.maps.crossSections.allSatisfy(\.projects))
        await session.maps.connect(store: store,materials: materials,height: .overworld,world: world,cache: nil,document: document,bounds: nil)
        let host = NSHostingView(rootView: WorkspaceOverlays(session: session,editing: editing).frame(width: 1200,height: 704)
            .font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()))
        host.frame = CGRect(x: 0,y: 0,width: 1200,height: 704)
        _ = try terrainPixels(in: host)
        XCTAssertFalse(session.previewShown)
        let before = descendants(host).filter { $0 is MapScrollInput.Control }.map { host.convert($0.bounds,from: $0) }
        XCTAssertEqual(before.count,3)
        let scene = try XCTUnwrap(descendants(host).first { $0 is MetalViewport })
        let sceneBounds = host.convert(scene.bounds,from: scene)
        XCTAssertEqual(sceneBounds.minX,Appearance.panelWidth,accuracy: 0.01)
        XCTAssertEqual(sceneBounds.maxX,host.bounds.maxX-Appearance.panelWidth,accuracy: 0.01)
        session.camera.position = SIMD3(8,70,8)
        session.updateMap(force: true)
        await session.maps.waitUntilIdle()
        editing.choose(BlockPosition(x: 1,y: 1,z: 1),extending: false)
        _ = try terrainPixels(in: host)
        await editing.projections.waitUntilIdle()
        _ = try terrainPixels(in: host,name: "selection-in-sidebar")
        XCTAssertTrue(session.previewShown)
        let model = try XCTUnwrap(descendants(host).first { $0 is SelectionModelCanvas })
        let modelBounds = host.convert(model.bounds,from: model)
        XCTAssertLessThanOrEqual(modelBounds.maxX,host.bounds.maxX)
        XCTAssertGreaterThanOrEqual(modelBounds.minX,0)
        XCTAssertLessThanOrEqual(modelBounds.maxX,Appearance.panelWidth)
        let maps = descendants(host).filter { $0 is MapScrollInput.Control }
        XCTAssertEqual(maps.count,3)
        XCTAssertEqual(maps.map { host.convert($0.bounds,from: $0) },before)
        session.previewShown = false
        _ = try terrainPixels(in: host,name: "map-restored-after-preview")
        XCTAssertEqual(descendants(host).filter { $0 is MapScrollInput.Control }.count,3)
        session.camera.position = SIMD3(2,70,3)
        session.updateMap(force: true)
        await session.maps.waitUntilIdle()
        XCTAssertEqual(session.maps.crossSections.map { $0.frame?.geometry?.mode },[.projection,.projection])
        XCTAssertEqual(session.maps.crossSections.map { $0.frame?.geometry?.plane },[8,8])
        for plane in session.maps.crossSections { session.maps.projectCrossSection(plane.projection,enabled: false) }
        await session.maps.waitUntilIdle()
        XCTAssertEqual(session.maps.crossSections.map { $0.frame?.geometry?.mode },[.slice,.slice])
        XCTAssertEqual(session.maps.crossSections.map { $0.frame?.geometry?.plane },[3,2])
        session.toolsShown = true
        _ = try terrainPixels(in: host)
        XCTAssertEqual(descendants(host).filter { $0 is MapScrollInput.Control }.count,3)
        session.toolsShown = false
        editing.clear()
        _ = try terrainPixels(in: host)
        XCTAssertFalse(session.previewShown)
        XCTAssertTrue(session.toolsShown)
        XCTAssertEqual(host.convert(scene.bounds,from: scene),sceneBounds)
        await session.maps.retire().value
        await editing.finish()
    }

    func testFlyingPastTheReadySliceKeepsItsEdgesCoveredUntilReplacement() {
        for projection in [MapProjection.north,.east] {
            let geometry = MapPlaneSession.geometry(at: SIMD3(8,80,8),height: .overworld,projection: projection)
            for offset in [-1000.0,0,1000] {
                var camera = SIMD3<Double>(8,500,8)
                camera[projection.horizontalAxis] += offset
                let region = MapPlaneSession.region(at: camera,height: .overworld,projection: projection,readyBounds: geometry.bounds)
                let left = region.position(.zero)[projection.horizontalAxis],right = region.position(SIMD2(repeating: 1))[projection.horizontalAxis]
                XCTAssertGreaterThanOrEqual(left,geometry.bounds.lower.vector[projection.horizontalAxis])
                XCTAssertLessThanOrEqual(right,geometry.bounds.upper.vector[projection.horizontalAxis]+1)
                XCTAssertEqual(region.height,192)
            }
        }
    }

    func testCrossSectionsPublishOnlyCompleteReplacements() async throws {
        let fixture = try SliceReplacementFixture()
        defer { try? FileManager.default.removeItem(at: fixture.world) }
        try await fixture.preload()
        fixture.start(x: 8,z: 8)
        await fixture.plane.waitUntilIdle()
        fixture.verifyPlane(8)
        fixture.start(x: 24,z: 9)
        await fixture.plane.waitUntilIdle()
        fixture.verifyPlane(9)
        fixture.verifyCompletePublications()
        await fixture.plane.retire().value
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0]+descendants($0) }
    }

}

@MainActor private func terrainPixels<V: View>(in host: NSHostingView<V>,name: String? = nil) throws -> Int {
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    host.layoutSubtreeIfNeeded()
    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds,to: bitmap)
    if let name,let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
        try XCTUnwrap(bitmap.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name+".png"))
    }
    var count = 0
    for y in stride(from: 160,to: bitmap.pixelsHigh-40,by: 2) {
        for x in stride(from: 20,to: bitmap.pixelsWide-20,by: 2) {
            guard let color = bitmap.colorAt(x: x,y: y)?.usingColorSpace(.deviceRGB) else { continue }
            if color.greenComponent > color.redComponent*1.15,color.greenComponent > color.blueComponent*1.25 { count += 1 }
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
    var session: EditorSession?
    var host: NSHostingView<AnyView>?

    init() throws {
        let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_LATENCY_WORLD"]
        temporary = path == nil
        world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        let store = WorldStore(world: world)
        self.store = store
        document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        let texture = TexturePixels(name: "stone",rgba: (0..<256).flatMap { _ in [UInt8(40),160,80,255] })
        materials = try temporary ? MaterialLibrary(textures: [texture],layers: ["stone":0]) : MaterialLibrary.load(from: LaunchOptions([]).assetURL())
    }

    func removeTemporaryWorld() {
        if temporary { try? FileManager.default.removeItem(at: world) }
    }

    func show(radius: Double) async throws {
        session = EditorSession(options: try LaunchOptions([]))
        let session = try XCTUnwrap(session)
        await session.maps.connect(store: store,materials: materials,height: .overworld,world: world,cache: nil,document: document,bounds: nil)
        try openBeforeDelivery(radius: radius)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        session.updateMap(force: true)
        await session.maps.waitUntilIdle()
        await session.maps.waitForOverview()
        await session.maps.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(100))
        try verifyDeliveryAndZoom(radius: radius)
        session.maps.centerOnCamera()
        await session.maps.waitUntilIdle()
        XCTAssertGreaterThan(try terrainPixels(in: makeHost(session)),8,"The prepared map must render too")
        await session.maps.retire().value
        host = nil
        self.session = nil
    }

    private func openBeforeDelivery(radius: Double) throws {
        let session = try XCTUnwrap(session)
        session.maps.shown = true
        session.maps.radius = radius
        session.camera.position = temporary ? SIMD3(8,124,8) : SIMD3(-188,124,190)
        host = makeHost(session)
        XCTAssertLessThanOrEqual(try terrainPixels(in: XCTUnwrap(host)),8)
    }

    private func verifyDeliveryAndZoom(radius: Double) throws {
        let session = try XCTUnwrap(session)
        XCTAssertGreaterThan(try terrainPixels(in: XCTUnwrap(host),name: "map-restored-\(Int(radius))"),8,"Already open M at radius \(radius) must display the delivered image")
        let anchor = SIMD2(0.3,0.7),beforeZoom = session.maps.region(.top).position(anchor)
        session.maps.zoom(2,anchor: anchor)
        for axis in 0..<3 { XCTAssertEqual(session.maps.region(.top).position(anchor)[axis],beforeZoom[axis],accuracy: 1e-7) }
        session.maps.zoom(0.00001,anchor: anchor)
        XCTAssertLessThanOrEqual(session.maps.region(.top).span,session.maps.maximumSpan(.top))
        let center = try XCTUnwrap(session.maps.frame).region.center
        XCTAssertEqual(session.maps.region(.top).center.x,center.x)
        XCTAssertEqual(session.maps.region(.top).center.z,center.z)
    }

    private func makeHost(_ session: EditorSession) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(MapWorkspace(session: session,usesMetal: false).frame(width: 800,height: 640)
            .font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle())))
        host.frame = CGRect(x: 0,y: 0,width: 800,height: 640)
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
        document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        plane.connect(store: store,materials: MaterialLibrary(textures: [],layers: [:]),height: .overworld,document: document)
        observation = plane.$content.compactMap { $0?.frame }.sink { [weak self] in self?.received.append($0) }
    }

    func preload() async throws {
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
    }

    func start(x: Double,z: Double) {
        plane.update(MapPlaneSession.geometry(at: SIMD3(x,80,z),height: .overworld,projection: .north),force: true)
    }

    func verifyPlane(_ z: Int) {
        XCTAssertEqual(plane.frame?.geometry?.plane,z)
        XCTAssertNotNil(plane.image)
    }

    func verifyCompletePublications() {
        XCTAssertGreaterThanOrEqual(received.count,2)
        XCTAssertTrue(received.allSatisfy(\.isComplete),"Do not replace the last complete slice with partial terrain")
        observation?.cancel()
    }
}
