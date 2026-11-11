import Assets
import Atlas
import AtlasCore
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class WorldAtlasWorkerTests: XCTestCase {
    private final class Statistics: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [WorldAtlasStatistics] = []
        private var warnings: [AtlasIssue] = []
        func append(_ event: WorldAtlasEvent) {
            if case .statistics(let value) = event { lock.withLock { values.append(value) } }
            if case .issue(let value) = event { lock.withLock { warnings.append(value) } }
        }
        var snapshot: [WorldAtlasStatistics] { lock.withLock { values } }
        var issues: [AtlasIssue] { lock.withLock { warnings } }
    }
    private func materials(issues: [String] = []) -> MaterialLibrary {
        MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(180), 100, 50, 255] })], layers: ["stone": 0], resourceIssues: issues)
    }

    func testRefreshRetriesFailedTilesAndResourceWarningsCrossTheWorkerBoundaryOnce() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let request = WorldAtlasRequest(world: world, client: world.appendingPathComponent("client.jar"), cache: root)
        let warning = "Replaced block texture assets/example/textures/block/stone.png: invalid metadata"
        let firstEvents = Statistics()
        let first = try await WorldAtlasWorker.build(request, materials: materials(issues: [warning, warning]), publish: firstEvents.append)
        XCTAssertEqual(firstEvents.issues.filter { $0.phase == "resources" }.map(\.reason), [warning])
        XCTAssertEqual(first.issues.filter { $0.phase == "resources" }.map(\.reason), [warning])
        let key = try XCTUnwrap(first.tiles.first { $0.level == first.level })
        let store = try AtlasTileStore(directory: root, sourceKey: first.sourceKey, world: world)
        let failed = AtlasTileAccumulator(key: key).finish(
            sourceKey: first.sourceKey, columns: 1, failed: 1,
            issues: [AtlasIssue(WorldError.invalid("Temporary read failure"), phase: "read", location: "0,0")])
        try store.write(failed)
        let refreshedEvents = Statistics()
        let refreshed = try await WorldAtlasWorker.build(request, materials: materials(issues: [warning]), publish: refreshedEvents.append)
        XCTAssertEqual(refreshed.sourceKey, first.sourceKey)
        XCTAssertEqual(refreshed.failed, 0)
        XCTAssertEqual(refreshedEvents.snapshot.last?.decodedColumns, 1)
        XCTAssertEqual(refreshedEvents.issues.filter { $0.phase == "resources" }.map(\.reason), [warning])
        XCTAssertEqual(try store.read(key)?.failed, 0)
        let cleanEvents = Statistics()
        let clean = try await WorldAtlasWorker.build(request, materials: materials(), publish: cleanEvents.append)
        XCTAssertTrue(cleanEvents.issues.isEmpty)
        XCTAssertFalse(clean.issues.contains { $0.phase == "resources" })
        XCTAssertEqual(cleanEvents.snapshot.last?.decodedColumns, 0)
    }

    func testColdWarmAndCorruptCacheKeepTheWorldReadOnly() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let source = try WorldAtlasSource.read(world: world)
        let request = WorldAtlasRequest(world: world, client: world.appendingPathComponent("client.jar"), cache: root)
        let statistics = Statistics()
        let first = try await WorldAtlasWorker.build(request, materials: materials(), publish: statistics.append)
        try first.validate()
        XCTAssertEqual(first.columns, 1)
        XCTAssertEqual(first.failed, 0)
        XCTAssertEqual(first.notGenerated, 0)
        let store = try AtlasTileStore(directory: root, sourceKey: first.sourceKey, world: world)
        let key = try XCTUnwrap(first.tiles.first)
        let file = store.file(key)
        let bytes = try Data(contentsOf: file)
        let date = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        let warm = try await WorldAtlasWorker.build(request, materials: materials(), publish: statistics.append)
        XCTAssertEqual(statistics.snapshot.count, 2)
        XCTAssertEqual(statistics.snapshot.first?.decodedColumns, 1)
        XCTAssertEqual(statistics.snapshot.last?.decodedColumns, 0)
        XCTAssertEqual(statistics.snapshot.last?.reusedTiles, 1)
        try XCTUnwrap(statistics.snapshot.last).validate()
        XCTAssertEqual(warm.sourceKey, first.sourceKey)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, date)
        XCTAssertEqual(try WorldAtlasCache.latest(root: root, world: world)?.sourceKey, first.sourceKey)
        var corrupt = bytes
        corrupt[corrupt.count / 2] ^= 1
        try corrupt.write(to: file)
        let repaired = try await WorldAtlasWorker.build(request, materials: materials())
        XCTAssertTrue(repaired.issues.contains { $0.phase == "cache" })
        XCTAssertNotNil(try store.read(key))
        XCTAssertEqual(try WorldAtlasSource.read(world: world), source)
    }

    func testQuotaRefusalAndExplicitCacheClearNeverWriteTheSource() throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let source = try WorldAtlasSource.read(world: world)
        do {
            let cache = try WorldAtlasCache(root: root, world: world, limit: 64)
            XCTAssertThrowsError(try cache.reserve(1024, at: root.appendingPathComponent("large.atlas")))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("large.atlas").path))
        try Data([1, 2, 3]).write(to: root.appendingPathComponent("small.atlas"))
        try WorldAtlasCache.clear(root: root, world: world)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)), ["atlas.owner", "atlas.writer", "small.atlas"])
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("small.atlas")), Data([1, 2, 3]))
        XCTAssertEqual(try WorldAtlasSource.read(world: world), source)
    }

    func testSavedChangesRebuildOnlyTilesWhoseTerrainOrMaterialsChanged() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let original = try XCTUnwrap(AnvilReader(world: world).source(.init(x: 0, z: 0)))
        var reader = NBTReader(try AnvilReader.payload(original))
        guard case .compound(var chunk) = try reader.read() else { return XCTFail("Expected a chunk") }
        var distant = chunk
        distant["xPos"] = .int(64)
        try AnvilWriter.write([.init(x: 64, z: 0): NBTWriter.encode(.compound(distant))], to: world.appendingPathComponent("region"))
        let request = WorldAtlasRequest(world: world, client: world.appendingPathComponent("client.jar"), cache: root)
        let statistics = Statistics()
        let first = try await WorldAtlasWorker.build(request, materials: materials(), publish: statistics.append)
        XCTAssertEqual(first.tileFingerprints?.count, 2)
        chunk["InhabitedTime"] = .long(987_654_321)
        try AnvilWriter.write([.init(x: 0, z: 0): NBTWriter.encode(.compound(chunk))], to: world.appendingPathComponent("region"))
        let changed = try WorldAtlasSource.read(world: world)
        let second = try await WorldAtlasWorker.build(request, materials: materials(), publish: statistics.append)
        XCTAssertNotEqual(second.sourceKey, first.sourceKey)
        XCTAssertEqual(statistics.snapshot.last?.decodedColumns, 1)
        XCTAssertEqual(statistics.snapshot.last?.reusedTiles, 1)
        XCTAssertEqual(try WorldAtlasSource.read(world: world), changed)
        let store = try AtlasTileStore(directory: root, sourceKey: second.sourceKey, world: world)
        for key in second.tiles { XCTAssertNotNil(try store.read(key)) }
        let other = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        _ = try await WorldAtlasWorker.build(request, materials: other, publish: statistics.append)
        XCTAssertEqual(statistics.snapshot.last?.decodedColumns, 2)
        XCTAssertEqual(statistics.snapshot.last?.reusedTiles, 0)
        XCTAssertEqual(try WorldAtlasSource.read(world: world), changed)
    }

    func testCancelledBuildDoesNotPublishACompletedManifest() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let request = WorldAtlasRequest(world: world, client: world.appendingPathComponent("client.jar"), cache: root)
        let material = materials()
        let task = Task { try await WorldAtlasWorker.build(request, materials: material) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("A cancelled atlas completed")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertNil(try WorldAtlasCache.latest(root: root, world: world))
    }
}
