import XCTest
@testable import Structura

final class VisitedMapTests: XCTestCase {
    func testLocalSliceSurvivesDecodedEvictionWithoutReadingTheSourceAgain() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world,byteLimit: 1),materials = MaterialLibrary(textures: [],layers: [:])
        let history = MapOverview(store: store,materials: materials,height: .overworld,world: world,cache: nil) { _ in }
        await history.enableHistory()
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let address = ColumnAddress(x: 0,z: 0)
        let read = try await store.read(address)
        let source = try XCTUnwrap(read)
        let evicted = await store.cachedColumns([address])
        XCTAssertTrue(evicted.isEmpty)
        let before = await store.statistics()
        let recovered = try await store.cartographyColumns([address])
        let geometry = MapGeometry(bounds: BlockSelection(BlockPosition(x: 0,y: -64,z: 0),BlockPosition(x: 15,y: 319,z: 15)),projection: .north,mode: .slice,plane: 4)
        let raster = try MapProjectionRaster.build(geometry,columns: recovered,materials: materials)
        let expected = try MapProjectionRaster.build(geometry,columns: [address:source],materials: materials)
        XCTAssertEqual(raster.pixels,expected.pixels)
        XCTAssertEqual(raster.depths,expected.depths)
        XCTAssertTrue(raster.pixels.contains { $0 != 0 })
        let after = await store.statistics()
        XCTAssertEqual(before.reads,after.reads)
        await store.setCartographyCenter(ColumnAddress(x: 100,z: 100))
        let outside = try await store.cartographyColumns([address])
        XCTAssertTrue(outside.isEmpty)
        await history.stop()
    }

    func testOpeningZoomingAndRestoringMapNeverReadsUntouchedTerrain() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let cache = world.appendingPathComponent("cartography"),materials = MaterialLibrary(textures: [],layers: [:])
        let store = WorldStore(world: world)
        let history = MapOverview(store: store,materials: materials,height: .overworld,world: world,cache: cache) { _ in }
        await history.enableHistory()
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let bounds = BlockSelection(BlockPosition(x: -512,y: -64,z: -512),BlockPosition(x: 511,y: 319,z: 511))
        let geometry = MapGeometry(bounds: bounds,projection: .top,mode: .surface,plane: 0)
        let empty = await history.project(geometry,view: DocumentView(),revision: 1)
        XCTAssertEqual(empty?.total,0)
        let initial = await store.statistics()
        XCTAssertEqual(initial.reads,0)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        let touched = await store.statistics()
        var expected: Data?
        for step in [1,2,8,1] {
            var request = geometry; request.step = step
            let value = await history.project(request,view: DocumentView(),revision: 2)
            let frame = try XCTUnwrap(value)
            XCTAssertTrue(frame.isComplete)
            XCTAssertEqual(frame.total,1)
            XCTAssertTrue(frame.pixels.contains { $0 != 0 })
            if step == 1 { if let expected { XCTAssertEqual(frame.pixels,expected) }; expected = frame.pixels }
        }
        let zoomed = await store.statistics()
        XCTAssertEqual(zoomed.reads,touched.reads)
        XCTAssertEqual(zoomed.decodes,touched.decodes)
        await history.waitForCache(); await history.stop()
        let fresh = WorldStore(world: world)
        let restored = MapOverview(store: fresh,materials: materials,height: .overworld,world: world,cache: cache) { _ in }
        await restored.enableHistory()
        let recovered = await restored.project(geometry,view: DocumentView(),revision: 3)
        XCTAssertEqual(recovered?.pixels,expected)
        XCTAssertTrue(recovered?.isComplete == true)
        let reopened = await fresh.statistics()
        XCTAssertEqual(reopened.reads,0)
        XCTAssertEqual(reopened.decodes,0)
        await restored.stop()
    }

    func testVisitedTileUpdatesAfterEditingAndUndoWithoutAdditionalReads() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world),materials = MaterialLibrary(textures: [],layers: [:])
        let history = MapOverview(store: store,materials: materials,height: .overworld,world: world,cache: nil) { _ in }
        await history.enableHistory()
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let address = ColumnAddress(x: 0,z: 0)
        let source = try await store.documentSource(address)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { _ in source }
        try await document.restore()
        let point = BlockPosition(x: 1,y: 15,z: 1)
        let geometry = MapGeometry(bounds: BlockSelection(BlockPosition(x: 0,y: 0,z: 0),BlockPosition(x: 15,y: 31,z: 15)),projection: .top,mode: .surface,plane: 0)
        let before = await history.project(geometry,view: DocumentView(),revision: 1)
        let change = try await document.fill(BlockSelection(point,point),with: BlockFill.air,id: UUID())
        await store.updateCartography(view: change.view,affected: change.affected)
        let changed = await history.project(geometry,view: change.view,revision: 2)
        XCTAssertNotEqual(changed?.depths,before?.depths)
        let undo = try await document.undo(id: UUID())
        await store.updateCartography(view: undo.view,affected: undo.affected)
        let restored = await history.project(geometry,view: undo.view,revision: 3)
        XCTAssertEqual(restored?.pixels,before?.pixels)
        XCTAssertEqual(restored?.depths,before?.depths)
        await history.stop()
    }

    func testLocalProjectionRefreshesWhenTerrainArrivesWithoutReadingItself() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world),materials = MaterialLibrary(textures: [],layers: [:])
        let history = MapOverview(store: store,materials: materials,height: .overworld,world: world,cache: nil) { _ in }
        await history.enableHistory()
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let output = MapFrameRecorder()
        let map = WorldMap(store: store,materials: materials) { output.append($0) }
        let geometry = MapGeometry(bounds: BlockSelection(BlockPosition(x: 0,y: 0,z: 0),BlockPosition(x: 15,y: 31,z: 15)),projection: .north,mode: .slice,plane: 4)
        await map.update(geometry: geometry,view: DocumentView(),revision: 1)
        await map.waitUntilIdle()
        let before = await store.statistics()
        XCTAssertEqual(before.reads,0)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        let touched = await store.statistics()
        await map.update(geometry: geometry,view: DocumentView(),revision: 2)
        await map.waitUntilIdle()
        let after = await store.statistics()
        XCTAssertEqual(after.reads,touched.reads)
        let frame = await MainActor.run { output.frames.last }
        XCTAssertTrue(frame?.pixels.contains { $0 != 0 } == true)
        await map.finish(); await history.stop()
    }
}

@MainActor private final class MapFrameRecorder: Sendable {
    var frames: [MapFrame] = []
    func append(_ frame: MapFrame) { frames.append(frame) }
}
