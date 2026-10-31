import Assets
import Atlas
import AtlasCore
import Foundation
import TestSupport
import WorldModel
import XCTest

final class WorldAtlasWorkerTests: XCTestCase {
    private final class Statistics: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [WorldAtlasStatistics] = []
        func append(_ event: WorldAtlasEvent) {
            if case .statistics(let value) = event { lock.withLock { values.append(value) } }
        }
        var snapshot: [WorldAtlasStatistics] { lock.withLock { values } }
    }
    private func materials() -> MaterialLibrary {
        MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(180), 100, 50, 255] })], layers: ["stone": 0])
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
        XCTAssertEqual(statistics.snapshot.count,2)
        XCTAssertEqual(statistics.snapshot.first?.decodedColumns,1)
        XCTAssertEqual(statistics.snapshot.last?.decodedColumns,0)
        XCTAssertEqual(statistics.snapshot.last?.reusedTiles,1)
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
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)), ["atlas.owner","atlas.writer","small.atlas"])
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("small.atlas")),Data([1,2,3]))
        XCTAssertEqual(try WorldAtlasSource.read(world: world), source)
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
