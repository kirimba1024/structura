import Assets
import Concurrency
import Document
import Formats
import MapsCore
import Meshing
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class MapIssueTests: XCTestCase {
    func testStructureSurfaceUsesItsDecodedColumnInsteadOfAnvilCompression() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let source = try StructureSource(value: value, file: root.appendingPathComponent("buffer.nbt"))
        let address = ColumnAddress(x: 0, z: 0)
        let store = WorldStore(world: root, structure: source)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let received = MapIssueResults()
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView()) { received.issues.append($0) }
        _ = try await store.source(address)
        await store.prepareCartographySurface([address])
        await overview.waitUntilIdle()
        XCTAssertTrue(received.issues.isEmpty, received.issues.map(\.message).joined(separator: "; "))
        let statistics = await overview.cachedSurfaceStatistics()
        XCTAssertEqual(statistics.failed, 0)
        XCTAssertEqual(statistics.prepared, 1)
        let surface = await overview.historyTiles[address]
        XCTAssertNotNil(surface)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.file.path))
        await overview.stop()
    }

    func testCorruptColumnReportsItsCauseWhileNeighborAndUnknownCoverageSurvive() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let damaged = try damage(fixture)
        let store = WorldStore(world: fixture.world, byteLimit: 0)
        let received = MapIssueResults()
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView()) { received.issues.append($0) }
        for address in [SaveWorldFixture.first, SaveWorldFixture.neighbor] { _ = try await store.source(address) }
        let columns = try await store.cartographyColumns([SaveWorldFixture.first, SaveWorldFixture.neighbor])
        XCTAssertNil(columns[SaveWorldFixture.first])
        XCTAssertEqual(columns[SaveWorldFixture.neighbor]?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        XCTAssertEqual(received.issues.count, 1)
        XCTAssertEqual(received.issues.first?.address, SaveWorldFixture.first)
        XCTAssertTrue(received.issues.first?.description.contains("NBT root must be a compound") == true)
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { received.frames.append($0) }
        let geometry = MapGeometry(bounds: BlockSelection(.zero, .init(x: 31, y: 15, z: 15)), projection: .top, mode: .slice, plane: 1)
        await map.update(geometry: geometry, view: DocumentView(), revision: 1, includeMarkers: false)
        await map.waitUntilIdle()
        let frame = try XCTUnwrap(received.frames.last)
        let damagedPixel = geometry.coordinate(.init(x: 1, y: 1, z: 1))
        let healthyPixel = geometry.coordinate(.init(x: 17, y: 1, z: 1))
        XCTAssertEqual(frame.known?[damagedPixel.x + damagedPixel.y * geometry.width], 0)
        XCTAssertEqual(frame.known?[healthyPixel.x + healthyPixel.y * geometry.width], 255)
        XCTAssertEqual(received.issues.count, 1)
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca")), damaged)
        await map.finish()
        await overview.stop()
    }

    func testCachedSurfaceReportsTheOriginalReadFailure() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        _ = try damage(fixture)
        let store = WorldStore(world: fixture.world)
        let received = MapIssueResults()
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView()) { received.issues.append($0) }
        _ = try await store.source(SaveWorldFixture.first)
        await store.prepareCartographySurface([SaveWorldFixture.first])
        await overview.waitUntilIdle()
        XCTAssertEqual(received.issues.count, 1)
        XCTAssertEqual(received.issues.first?.address, SaveWorldFixture.first)
        XCTAssertTrue(received.issues.first?.message.contains("NBT root must be a compound") == true)
        let statistics = await overview.cachedSurfaceStatistics()
        XCTAssertEqual(statistics.failed, 1)
        await overview.stop()
    }

    func testNotGeneratedColumnRemainsUnknownWithoutAnIssueOrRetry() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        var fields = try SaveWorldFixture.fields(fixture.root())
        fields["Status"] = .string("minecraft:carvers")
        try AnvilWriter.write([SaveWorldFixture.first: try NBTWriter.encode(.compound(fields))], to: fixture.world.appendingPathComponent("region"))
        let store = WorldStore(world: fixture.world)
        let received = MapIssueResults()
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView()) { received.issues.append($0) }
        let read = try await store.inputs(SaveWorldFixture.first)
        let inputs = try XCTUnwrap(read)
        for _ in 0..<3 {
            await store.prepareCartographySurface([SaveWorldFixture.first])
            await store.prepareCachedCartography(inputs)
            await overview.waitUntilIdle()
        }
        let statistics = await overview.cachedSurfaceStatistics()
        XCTAssertEqual(statistics.notGenerated, 1)
        XCTAssertEqual(statistics.failed, 0)
        let known = await store.knownCartographySources([SaveWorldFixture.first])
        XCTAssertEqual(known, 0)
        let columns = try await store.cartographyColumns([SaveWorldFixture.first])
        XCTAssertTrue(columns.isEmpty)
        XCTAssertTrue(received.issues.isEmpty)
        await overview.stop()
    }

    func testRefreshRejectsTheFailureOfAnObsoleteDecode() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        _ = try damage(fixture)
        let pool = WorkPool(name: "Map issue invalidation", count: 1)
        let received = MapIssueResults()
        let store = WorldStore(world: fixture.world, mapIO: pool)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView()) { received.issues.append($0) }
        _ = try await store.source(SaveWorldFixture.first)
        let began = expectation(description: "Map decoder occupied")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let blocking = Task {
            try await pool.run {
                began.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [began], timeout: 3)
        let reading = Task { try await store.cartographyColumns([SaveWorldFixture.first]) }
        let deadline = Date(timeIntervalSinceNow: 3)
        while pool.outstanding < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(pool.outstanding, 2)
        await store.refresh(DocumentPersistence.world(fixture.world), affected: [SaveWorldFixture.first])
        release.signal()
        try await blocking.value
        do {
            _ = try await reading.value
            XCTFail("Obsolete map decode was accepted")
        } catch is CancellationError {}
        XCTAssertTrue(received.issues.isEmpty)
        await overview.stop()
    }

    private func damage(_ fixture: SaveWorldFixture) throws -> Data {
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        var data = try Data(contentsOf: file)
        let offset = (Int(data[0]) << 16 | Int(data[1]) << 8 | Int(data[2])) * 4096
        data[offset + 4] = 3
        data[offset + 5] = 127
        try data.write(to: file)
        return data
    }
}

@MainActor private final class MapIssueResults {
    var issues: [MapIssue] = []
    var frames: [MapFrame] = []
}
