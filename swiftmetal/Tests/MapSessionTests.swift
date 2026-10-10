import XCTest
@testable import Structura

@MainActor final class MapSessionTests: XCTestCase {
    func testQueuedRequestKeepsItsProjectionAndPlaneUntilAnotherRequestStarts() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) {
            try await store.documentSource($0)
        }
        try await document.restore()
        let maps = MapSession()
        await maps.connect(store: store,materials: MaterialLibrary(textures: [],layers: [:]),height: .overworld,document: document,bounds: nil)
        maps.update(position: SIMD3(8,90,8),sideVisible: false)
        maps.shown = true
        maps.chooseMode(.slice)
        maps.setPlane(1)
        maps.projection = .east
        maps.slice = 9
        await maps.waitUntilIdle()
        let original = try XCTUnwrap(maps.contents[.north]?.frame.geometry)
        XCTAssertEqual(original.projection,.north)
        XCTAssertEqual(original.plane,1)
        XCTAssertNil(maps.contents[.east])
        maps.setPlane(2)
        await maps.waitUntilIdle()
        let updated = try XCTUnwrap(maps.contents[.east]?.frame.geometry)
        XCTAssertEqual(updated.projection,.east)
        XCTAssertEqual(updated.plane,2)
        await maps.stop(); await maps.finish()
    }

    func testSliceStartsWithTheSidePlaneAndChangingDirectionPreservesItsModeAndZoom() {
        let maps = MapSession(),camera = SIMD3<Double>(66.3,175.4,94.1)
        maps.update(position: camera,sideVisible: false)
        maps.shown = true
        maps.chooseMode(.slice)
        XCTAssertEqual(maps.projection,.north)
        XCTAssertEqual(maps.effectivePlane,94)
        XCTAssertEqual(maps.region(.north).span,maps.crossSections[0].span)
        maps.setPlane(90)
        let span = maps.region(.north).span
        for direction in [MapProjection.south,.west,.east,.top,.north] {
            maps.selectProjection(direction)
            XCTAssertEqual(maps.mode,.slice)
            XCTAssertEqual(maps.projection,direction)
            XCTAssertEqual(maps.region(direction).span,span)
        }
        XCTAssertNil(maps.slice)
        XCTAssertEqual(maps.effectivePlane,94)
    }

    func testSliceAndProjectionCoverTheWorldHeightWhenCameraIsAboveTerrain() {
        for mode in [MapMode.slice,.projection] {
            let geometry = MapGeometry.viewport(center: SIMD3(66,175,94),radius: 5.5,projection: .north,
                mode: mode,plane: 94,worldHeight: .overworld,documentBounds: nil)
            XCTAssertEqual(geometry.bounds.lower.y,-64)
            XCTAssertEqual(geometry.bounds.upper.y,319)
        }
        let region = MapPlaneSession.region(at: SIMD3(66,175,94),height: .overworld,projection: .north,
            occupiedHeight: WorldHeight(minimum: -64,height: 145),span: 192,aspect: 0.625)
        let ground = region.coordinates(SIMD3(66,64,94))
        XCTAssertTrue((0...1).contains(ground.y))
        XCTAssertLessThan(region.center.y,175)
        XCTAssertLessThanOrEqual(region.position(.zero).y,81)
        XCTAssertGreaterThanOrEqual(region.position(SIMD2(repeating: 1)).y,-64)
    }

    func testCrossSectionKeepsGroundVisibleAboveTheWorldAndTracksLatestFlightPosition() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) {
            try await store.documentSource($0)
        }
        try await document.restore()
        let maps = MapSession()
        await maps.connect(store: store,materials: MaterialLibrary(textures: [],layers: [:]),height: .overworld,document: document,bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        for index in 0..<100 {
            maps.update(position: SIMD3(Double(index),366,Double(index)),sideVisible: true)
            await Task.yield()
        }
        maps.update(position: SIMD3(8,366,8),sideVisible: true)
        await maps.waitUntilIdle()
        let frame = try XCTUnwrap(maps.crossSections[0].frame),geometry = try XCTUnwrap(frame.geometry)
        XCTAssertEqual(geometry.plane,8)
        XCTAssertEqual(geometry.bounds.lower.y,-64)
        XCTAssertEqual(geometry.bounds.upper.y,319)
        let viewport = maps.crossSectionRegion(at: SIMD3(8,366,8))
        XCTAssertGreaterThanOrEqual(frame.region.height,viewport.height)
        XCTAssertLessThanOrEqual(viewport.position(.zero).y,Double(geometry.bounds.upper.y+1))
        XCTAssertTrue(frame.pixels.contains { $0 != 0 })
        await maps.retire().value
    }

    func testApproximatePointPickingReadsTheExactSurface() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let maps = MapSession()
        await maps.connect(store: store,materials: MaterialLibrary(textures: [],layers: [:]),height: WorldHeight(minimum: 0,height: 16),document: document,bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        let resolved = expectation(description: "Exact surface point")
        XCTAssertTrue(maps.resolvePoint(BlockPosition(x: 1,y: 3,z: 1),projection: .top) { point in
            XCTAssertEqual(point,BlockPosition(x: 1,y: 15,z: 1))
            resolved.fulfill()
        })
        await fulfillment(of: [resolved],timeout: 3)
        await maps.retire().value
    }

    func testCancelledPointPickingCannotPublishItsLateRead() async throws {
        try await closePicking(retiring: false)
    }

    func testRetiredPointPickingCannotPublishIntoTheNextDocument() async throws {
        try await closePicking(retiring: true)
    }

    func testChangingMapModeRejectsThePendingPointRead() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let began = expectation(description: "Point read began"),source = DelayedMapPointSource(began: began)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { await source.read($0) }
        try await document.restore()
        let maps = MapSession()
        await maps.connect(store: WorldStore(world: world),materials: MaterialLibrary(textures: [],layers: [:]),height: WorldHeight(minimum: 0,height: 16),document: document,bounds: nil)
        maps.shown = true
        var published = false
        XCTAssertTrue(maps.resolvePoint(.init(x: 1,y: 3,z: 1),projection: .top) { _ in published = true })
        await fulfillment(of: [began],timeout: 3)
        maps.chooseMode(.slice)
        await source.release()
        await maps.waitForPicking()
        await Task.yield()
        XCTAssertFalse(published)
        XCTAssertEqual(maps.mode,.slice)
        await maps.retire().value
    }

    private func closePicking(retiring: Bool) async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let began = expectation(description: "Point read began")
        let source = DelayedMapPointSource(began: began)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { await source.read($0) }
        try await document.restore()
        let maps = MapSession()
        await maps.connect(store: WorldStore(world: world),materials: MaterialLibrary(textures: [],layers: [:]),height: WorldHeight(minimum: 0,height: 16),document: document,bounds: nil)
        let published = expectation(description: "Closed picking must not publish")
        published.isInverted = true
        XCTAssertTrue(maps.resolvePoint(BlockPosition(x: 1,y: 3,z: 1),projection: .top) { _ in published.fulfill() })
        await fulfillment(of: [began],timeout: 3)
        if retiring { await maps.retire().value } else { maps.cancelPicking() }
        await source.release()
        await fulfillment(of: [published],timeout: 0.2)
        await maps.retire().value
    }

    func testStructureSurfaceHeightFollowsGrowthAndUndoEvenWithoutChangedColumns() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("structure.nbt"),stone = BlockState(name: "minecraft:stone",properties: [:])
        try StructureFormat.write(BlockClipboard(dataVersion: 3955,size: SIMD3(2,2,2),palette: [stone],indices: Array(repeating: 0,count: 8),objects: []),to: file)
        let source = try StructureSource(file: file),store = WorldStore(world: file,structure: source)
        let document = WorldDocument(world: file,draft: DocumentDraft(world: file,directory: root.appendingPathComponent("draft")),bounds: source.bounds,persistence: DocumentPersistence.structure(source)) { try await store.documentSource($0) }
        try await document.restore()
        let maps = MapSession()
        await maps.connect(store: store,materials: MaterialLibrary(textures: [],layers: [:]),height: .overworld,document: document,bounds: source.bounds)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        maps.update(position: .zero,sideVisible: false,force: true)
        await maps.waitUntilIdle()
        let initial = try XCTUnwrap(maps.contents[.top]?.frame)
        XCTAssertEqual(initial.geometry?.bounds.upper.y,1)
        let extent = BlockSelection(BlockPosition(x: 0,y: -3,z: 0),BlockPosition(x: 1,y: 33,z: 1))
        let growth = try await document.growStructure(to: extent,id: UUID())
        XCTAssertTrue(growth.affected.isEmpty)
        await maps.documentChanged(growth)
        maps.update(position: .zero,sideVisible: false,force: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.contents[.top]?.frame.geometry?.bounds.lower.y,-3)
        XCTAssertEqual(maps.contents[.top]?.frame.geometry?.bounds.upper.y,33)
        await maps.documentChanged(try await document.undo(id: UUID()))
        maps.update(position: .zero,sideVisible: false,force: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.contents[.top]?.frame.geometry?.bounds.upper.y,1)
        XCTAssertEqual(maps.contents[.top]?.frame.pixels,initial.pixels)
        await maps.retire().value
    }

    func testAnOldDocumentChangeCannotLowerTheSurfaceRevision() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let maps = MapSession(),position = SIMD3<Double>(1,2,1)
        await maps.connect(store: store,materials: MaterialLibrary(textures: [],layers: ["stone":1]),height: .overworld,document: document,bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        let original = await document.snapshot()
        maps.update(position: position,sideVisible: false,force: true)
        await maps.waitUntilIdle()
        let point = BlockPosition(x: 1,y: 1,z: 1)
        let change = try await document.fill(BlockSelection(point,point),with: BlockState.air,id: UUID())
        await maps.documentChanged(change)
        maps.update(position: position,sideVisible: false,force: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.contents[.top]?.frame.documentRevision,1)
        await maps.documentChanged(DocumentChange(view: original,affected: [],changedBlocks: 0,label: "Old result"))
        maps.update(position: position,sideVisible: false,force: true)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.contents[.top]?.frame.documentRevision,1)
        await maps.retire().value
    }

    func testReturningFromCavesRestoresTheSurfaceMinimap() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let maps = MapSession()
        await maps.connect(store: store,materials: MaterialLibrary(textures: [],layers: [:]),height: .overworld,document: document,bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        maps.update(position: SIMD3(8,8,8),sideVisible: false)
        await maps.waitUntilIdle()
        let mini = try XCTUnwrap(maps.frame)
        maps.shown = true
        maps.chooseMode(.cave)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.contents[.top]?.frame.geometry?.mode,.cave)
        maps.shown = false
        maps.returnToScene()
        XCTAssertEqual(maps.frame?.geometry?.mode,.surface)
        XCTAssertEqual(maps.frame?.pixels,mini.pixels)
        await maps.retire().value
    }

    func testCavesAndSlicesKeepTheChosenZoomBeyondLocalDataCoverage() {
        let maps = MapSession()
        let camera = SIMD3<Double>(-100,70,200)
        maps.update(position: camera,sideVisible: false)
        maps.shown = true
        for mode in [MapMode.cave,.slice,.cutaway] {
            maps.radius = 100_000
            maps.chooseMode(mode)
            XCTAssertEqual(maps.region(.top).center,camera)
            XCTAssertGreaterThanOrEqual(maps.region(.top).span,16)
            maps.zoom(0.00001)
            XCTAssertGreaterThan(maps.region(.top).span,Double(TerrainRange.blocks*2+16))
            let zoomed = maps.region(.top)
            maps.update(position: camera,sideVisible: false,force: true)
            XCTAssertEqual(maps.region(.top),zoomed)
            let region = maps.region(.top)
            maps.fitWorld()
            XCTAssertEqual(maps.region(.top).span,region.span)
            XCTAssertEqual(maps.region(.top).center,region.center)
        }
    }

    func testNavigationKeepsWorldAnchorAndCanBeUsedWithoutEditorSession() async {
        let maps = MapSession()
        maps.update(position: SIMD3(-320,70,546),sideVisible: false)
        maps.shown = true
        let anchor = SIMD2(0.2,0.8),before = maps.region(.top).position(anchor),span = maps.region(.top).span
        maps.zoom(0.125,anchor: anchor)
        XCTAssertEqual(maps.region(.top).span,span*8)
        for axis in 0..<3 { XCTAssertEqual(maps.region(.top).position(anchor)[axis],before[axis],accuracy: 0.00001) }
        maps.centerOnCamera()
        XCTAssertEqual(maps.region(.top).center,SIMD3(-320,70,546))
        maps.focus(.north)
        maps.chooseMode(.cave)
        XCTAssertEqual(maps.projection,.top)
        maps.marker = BlockPosition(x: 1,y: 2,z: 3)
        await maps.retire().value
        XCTAssertNil(maps.marker)
        XCTAssertNil(maps.pinnedCenter)
    }

    func testRetiredDocumentCannotRestoreItsMapAfterBackgroundWorkFinishes() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: Array(repeating: 255,count: 1024))],layers: ["stone":0])
        let maps = MapSession()
        await maps.connect(store: store,materials: materials,height: .overworld,document: document,bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        maps.update(position: SIMD3(1,2,1),sideVisible: true,force: true)
        maps.update(position: SIMD3(1,2,1),sideVisible: false,force: true)
        await maps.retire().value
        await maps.waitUntilIdle()
        XCTAssertNil(maps.frame)
        XCTAssertNil(maps.crossSections[0].frame)
        XCTAssertTrue(maps.contents.isEmpty)
    }

    func testSameCameraPositionRefreshesTheCrossSectionAfterAnEdit() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: Array(repeating: 255,count: 1024))],layers: ["stone":0])
        let maps = MapSession(),position = SIMD3<Double>(1,2,1)
        for plane in maps.crossSections { plane.projects = false }
        await maps.connect(store: store,materials: materials,height: .overworld,document: document,bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        maps.update(position: position,sideVisible: true,force: true)
        await maps.waitUntilIdle()
        let before = try XCTUnwrap(maps.crossSections[0].frame)
        let point = BlockPosition(x: 1,y: 1,z: 1)
        _ = try await document.fill(BlockSelection(point,point),with: BlockState.air,id: UUID())
        maps.update(position: position,sideVisible: true,force: true)
        maps.update(position: position,sideVisible: true,force: true)
        await maps.waitUntilIdle()
        let after = try XCTUnwrap(maps.crossSections[0].frame)
        XCTAssertGreaterThan(after.revision,before.revision)
        XCTAssertNotEqual(after.pixels,before.pixels)
        await maps.retire().value
    }
}

private actor DelayedMapPointSource {
    let began: XCTestExpectation
    private var waiter: CheckedContinuation<Void,Never>?

    init(began: XCTestExpectation) { self.began = began }

    func read(_ address: ColumnAddress) async -> DocumentSource {
        began.fulfill()
        await withCheckedContinuation { waiter = $0 }
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        let page = SectionPage(y: 0,palette: [stone],indices: Array(repeating: 0,count: 4096))
        return DocumentSource(column: ChunkColumn(address: address,dataVersion: 3955,sections: [0: page],sourceBytes: 0,fingerprint: 1),digest: Data([1]))
    }

    func release() { waiter?.resume(); waiter = nil }
}
