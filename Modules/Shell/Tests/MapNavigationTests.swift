import Analysis
import Assets
import Document
import Formats
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapNavigationTests: XCTestCase {
    func testSurfaceUsesPreparedTilesAndReusesTheCompleteViewport() async throws {
        let fixture = try SurfaceNavigationFixture()
        defer { fixture.removeTemporaryWorld() }
        try await fixture.prepareSources()
        await fixture.map.useOverview(fixture.overview)
        await fixture.request(revision: 1)
        await fixture.map.waitUntilIdle()
        fixture.verifyRefinement()
        let firstReads = await fixture.store.statistics().reads
        let firstPixels = fixture.received.last?.pixels
        let repeatedStart = Date()
        await fixture.request(revision: 2)
        await fixture.map.waitUntilIdle()
        let repeatedSeconds = Date().timeIntervalSince(repeatedStart)
        let repeatedReads = await fixture.store.statistics().reads
        XCTAssertEqual(repeatedReads, firstReads)
        XCTAssertEqual(fixture.received.last?.pixels, firstPixels)
        if !fixture.temporary {
            print("SURFACE_NAVIGATION first reads \(firstReads), repeated reads \(repeatedReads-firstReads), repeated \(repeatedSeconds) s")
        }
        await fixture.map.finish()
        await fixture.overview.stop()
    }

    func testUnreadColumnsRemainUnknownInsteadOfBecomingEmptyTerrain() async throws {
        let fixture = try SurfaceNavigationFixture(useExternalWorld: false)
        defer { fixture.removeTemporaryWorld() }
        try await fixture.prepareSources()
        await fixture.map.useOverview(fixture.overview)
        await fixture.request(revision: 1)
        await fixture.map.waitUntilIdle()
        fixture.verifyAbsentCoverage()
        await fixture.map.finish()
        await fixture.overview.stop()
    }

    func testOnlySuccessfulTeleportClosesTheMapAndReturnsToFly() async throws {
        let world = try makeNavigationWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("draft").path]))
        session.open(world)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        session.camera.position = SIMD3(1, 75.25, 1)
        session.openMap(.top)
        session.mapClick(BlockPosition(x: 40, y: 0, z: -40), teleport: true, exact: false, projection: .top)
        await session.maps.waitForPicking()
        XCTAssertEqual(session.camera.position, SIMD3(1, 75.25, 1))
        XCTAssertTrue(session.maps.shown)
        XCTAssertNil(session.editing?.selection)
        session.mapClick(BlockPosition(x: 1, y: 100, z: 1), teleport: true, exact: false, projection: .top)
        await session.maps.waitForPicking()
        XCTAssertEqual(session.camera.position, SIMD3(1.5, 17, 1.5))
        XCTAssertFalse(session.maps.shown)
        XCTAssertTrue(session.isFlying)
        XCTAssertEqual(session.maps.marker, BlockPosition(x: 1, y: 15, z: 1))
        XCTAssertNil(session.editing?.selection)
        await session.shutdown()
    }

    func testLocalMapKeepsReadyPinnedPasteThroughSearchAndUndo() async throws {
        let world = try makeNavigationWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("draft").path]))
        session.open(world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        let original = await editing.document.snapshot().stateDigest
        session.setApplyImmediately(false)
        let source = BlockPosition(x: 5, y: 15, z: 5)
        editing.select(BlockSelection(source, source))
        session.copySelection()
        await editing.waitForAction()
        session.pasteClipboard()
        editing.setPlacementCoordinate(.y, to: 16)
        await editing.previewWork.wait()
        let preview = try XCTUnwrap(editing.presentedPreview)
        let render = try XCTUnwrap(preview.render?.identity)
        let position = try XCTUnwrap(preview.proposal.placement?.origin)
        XCTAssertEqual(position.y, 16)
        XCTAssertTrue(editing.hasReadyPinnedPlacement)

        session.toggleMap()
        XCTAssertEqual(session.destination, .map(nil))
        XCTAssertTrue(editing.hasReadyPinnedPlacement)
        session.mapClick(BlockPosition(x: 1, y: 15, z: 1), teleport: true, exact: true, projection: .top)
        XCTAssertEqual(session.destination, .scene)
        session.openMap(.top)
        session.maps.chooseMode(.isometric)
        await session.maps.waitUntilIdle()
        let navigation = MapIsometricNavigation()
        let ray = BlockRay(origin: SIMD3(1.5, 24, 1.5), direction: SIMD3(0, -1, 0))
        navigation.click(ray, in: session, count: 2)
        await navigation.waitUntilIdle()
        XCTAssertEqual(session.destination, .scene)
        XCTAssertEqual(session.camera.position, SIMD3(1.5, 17, 1.5))
        session.openSearch()
        XCTAssertEqual(session.toolWorkspace, .search)
        session.closeTools()

        XCTAssertEqual(session.selectedPointerTool, .paint)
        XCTAssertTrue(editing.hasReadyPinnedPlacement)
        XCTAssertEqual(editing.previewGeneration, preview.generation)
        XCTAssertEqual(editing.presentedPreview?.render?.identity, render)
        XCTAssertEqual(editing.preview?.placement?.origin, position)
        XCTAssertFalse(editing.previewWork.running)
        XCTAssertTrue(EditorCommand.apply.enabled(in: session))
        XCTAssertTrue(EditorCommand.cancel.enabled(in: session))
        EditorCommand.apply.perform(in: session)
        await editing.waitForAction()
        let applied = await editing.document.snapshot().stateDigest
        XCTAssertNotEqual(applied, original)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(undone, original)
        await session.shutdown()
    }

    func testUnreadableTerrainDoesNotBecomeCachedEmptySurface() async throws {
        let fixture = try SurfaceNavigationFixture(useExternalWorld: false)
        defer { fixture.removeTemporaryWorld() }
        try fixture.damageSource()
        try await fixture.prepareSources()
        await fixture.map.useOverview(fixture.overview)
        await fixture.request(revision: 1)
        await fixture.map.waitUntilIdle()
        fixture.verifyUnreadableCoverage()
        try fixture.restoreSource()
        await fixture.store.refresh(DocumentPersistence.world(fixture.world), affected: [ColumnAddress(x: 0, z: 0)])
        try await fixture.prepareSources()
        await fixture.request(revision: 2)
        await fixture.map.waitUntilIdle()
        XCTAssertEqual(fixture.received.last?.isComplete, true)
        XCTAssertTrue(fixture.received.last?.pixels.contains { $0 != 0 } == true)
        await fixture.map.finish()
        await fixture.overview.stop()
    }
}

@MainActor private final class SurfaceNavigationFixture {
    let world: URL
    let temporary: Bool
    let store: WorldStore
    let materials: MaterialLibrary
    let overview: MapOverview
    let map: WorldMap
    let frames: SurfaceNavigationFrames
    var received: [MapFrame] { frames.values }
    var sourceData: Data?

    init(useExternalWorld: Bool = true) throws {
        let path = useExternalWorld ? ProcessInfo.processInfo.environment["STRUCTURA_MAP_NAVIGATION_WORLD"] : nil
        temporary = path == nil
        world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        store = WorldStore(world: world)
        materials = try temporary ? MaterialLibrary(textures: [], layers: [:]) : TestResources.materials()
        overview = MapOverview(store: store, materials: materials)
        let frames = SurfaceNavigationFrames()
        self.frames = frames
        map = WorldMap(store: store, materials: materials, localPresentation: true) { frames.values.append($0) }
    }

    func prepareSources() async throws {
        await overview.setLocalCenter(ColumnAddress(x: 0, z: temporary ? 0 : 71))
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        if temporary {
            _ = try? await store.read(ColumnAddress(x: 0, z: 0))
        } else {
            for z in 39...103 {
                for x in -32...32 {
                    _ = try? await store.read(ColumnAddress(x: x, z: z))
                }
            }
        }
        await overview.waitUntilIdle()
    }

    func request(revision: UInt64) async {
        await map.update(
            center: ColumnAddress(x: 0, z: temporary ? 0 : 71), radius: 32, slice: nil, view: DocumentView(), revision: revision,
            position: temporary ? SIMD3(0, 80, 0) : SIMD3(40, 80, 1142), detailed: true)
    }

    func verifyRefinement() {
        XCTAssertEqual(received.count, 1)
        XCTAssertTrue(received.dropLast().allSatisfy { !$0.isComplete })
        guard let frame = received.last else {
            XCTFail("Surface must refine beyond the overview")
            return
        }
        XCTAssertTrue(frame.isComplete)
        XCTAssertLessThanOrEqual(frame.geometry!.step, 6)
        XCTAssertGreaterThan(frame.width, 96)
        XCTAssertTrue(frame.pixels.contains { $0 != 0 })
        if !temporary {
            print(
                "SURFACE_NAVIGATION ready viewport 1040 blocks, \(frame.width) pixels; first \(frames.times.first ?? 0) s, complete \(frames.times.last ?? 0) s"
            )
            if let image = try? ExportImages.png([UInt8](frame.pixels), width: frame.imageWidth, height: frame.imageHeight) {
                try? image.write(to: URL(fileURLWithPath: "/tmp/structura-surface-refined-A.png"))
            }
        }
    }

    func verifyAbsentCoverage() {
        guard let frame = received.last, let geometry = frame.geometry, let known = frame.known else {
            XCTFail("No refined surface")
            return
        }
        let point = geometry.coordinate(BlockPosition(x: 40, y: 0, z: -40))
        let i = point.x + point.y * geometry.width
        XCTAssertEqual(known[i], 0, "Unvisited terrain must remain unknown")
        XCTAssertEqual(frame.pixels[i * 4 + 3], 0)
        XCTAssertEqual(frame.depths?[i], -1)
    }

    func damageSource() throws {
        let file = world.appendingPathComponent("region/r.0.0.mca")
        var data = try Data(contentsOf: file)
        sourceData = data
        let sector = Int(data[0]) << 16 | Int(data[1]) << 8 | Int(data[2])
        data[sector * 4096 + 4] = 99
        try data.write(to: file)
    }

    func restoreSource() throws {
        try XCTUnwrap(sourceData).write(to: world.appendingPathComponent("region/r.0.0.mca"))
    }

    func verifyUnreadableCoverage() {
        guard let frame = received.last, let geometry = frame.geometry else {
            XCTFail("No refined surface")
            return
        }
        let point = geometry.coordinate(BlockPosition(x: 8, y: 0, z: 8))
        let i = point.x + point.y * geometry.width
        XCTAssertEqual(frame.known?[i], 0, "A read error is not evidence of empty terrain")
        XCTAssertTrue(frame.isComplete, "Ready describes the local frame, not coverage of unreadable terrain")
    }

    func removeTemporaryWorld() {
        if temporary { try? FileManager.default.removeItem(at: world) }
    }
}

@MainActor private final class SurfaceNavigationFrames {
    let started = Date()
    var times: [Double] = []
    var values: [MapFrame] = [] { didSet { times.append(Date().timeIntervalSince(started)) } }
}

private func makeNavigationWorld() throws -> URL {
    let world = try makeTestWorld()
    let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
    try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
    return world
}
