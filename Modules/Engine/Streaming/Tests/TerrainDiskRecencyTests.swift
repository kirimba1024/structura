import Foundation
import Meshing
import SQLite3
import Streaming
import WorldModel
import XCTest

final class TerrainDiskRecencyTests: XCTestCase {
    func testRepeatedReadsPersistTheirUseTogetherWhenFlushed() throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let cache = TerrainDiskCache(directory: path, byteLimit: 2 << 20)
        let payload = Data([4, 2])
        XCTAssertTrue(try cache.write(payload, key: key(0)))
        let observer = try CacheInspection(path)
        try observer.execute("UPDATE entries SET used=1")
        for _ in 0..<32 { XCTAssertEqual(try cache.read(key(0)), payload) }
        XCTAssertEqual(try observer.integer("SELECT used FROM entries"), 1)
        try cache.flush()
        XCTAssertGreaterThan(try observer.integer("SELECT used FROM entries"), 1)
        let reopened = TerrainDiskCache(directory: path, byteLimit: 2 << 20)
        XCTAssertEqual(try reopened.read(key(0)), payload)
    }

    func testLongReadStreamPersistsBoundedBatchesAndRemovalDoesNotRestoreRecords() throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let cache = TerrainDiskCache(directory: path, byteLimit: 2 << 20)
        let payload = Data([4, 2])
        for index in 0..<260 { XCTAssertTrue(try cache.write(payload, key: key(index))) }
        let observer = try CacheInspection(path)
        try observer.execute("UPDATE entries SET used=1")
        for index in 0..<260 { XCTAssertEqual(try cache.read(key(index)), payload) }
        XCTAssertGreaterThan(try observer.integer("SELECT count(*) FROM entries WHERE used>1"), 0)
        try cache.remove(key(259))
        XCTAssertNil(try cache.read(key(1000)))
        try cache.flush()
        XCTAssertEqual(try observer.integer("SELECT count(*) FROM entries WHERE used>1"), 259)
        XCTAssertNil(try cache.read(key(259)))
        XCTAssertEqual(try observer.integer("SELECT bytes FROM budget"), try observer.integer("SELECT sum(length(payload)+length(key)+64) FROM entries"))
    }

    func testPendingUseProtectsTheOldestRecordBeforeBudgetEviction() throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let cache = TerrainDiskCache(directory: path, byteLimit: 1 << 20)
        let payload = Data(repeating: 42, count: 32768)
        for index in 0..<11 { XCTAssertTrue(try cache.write(payload, key: key(index))) }
        let observer = try CacheInspection(path)
        for index in 0..<11 { try observer.execute("UPDATE entries SET used=\(index+1) WHERE key=X'\(String(format: "%04x",index))'") }
        XCTAssertEqual(try cache.read(key(0)), payload)
        XCTAssertTrue(try cache.write(payload, key: key(11)))
        XCTAssertEqual(try cache.read(key(0)), payload)
        XCTAssertNil(try cache.read(key(1)))
        try cache.flush()
        let reopened = TerrainDiskCache(directory: path, byteLimit: 1 << 20)
        XCTAssertEqual(try reopened.read(key(0)), payload)
        XCTAssertNil(try reopened.read(key(1)))
        XCTAssertEqual(try observer.integer("SELECT count(*) FROM entries"), 11)
    }

    func testFailedRecencyFlushDoesNotGrowThePendingBatch() throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let cache = TerrainDiskCache(directory: path, byteLimit: 2 << 20)
        let payload = Data([4, 2])
        for index in 0..<260 { XCTAssertTrue(try cache.write(payload, key: key(index))) }
        let observer = try CacheInspection(path)
        try observer.execute("UPDATE entries SET used=1")
        try observer.execute("CREATE TRIGGER reject_cache_touch BEFORE UPDATE OF used ON entries BEGIN SELECT RAISE(ABORT,'injected recency failure'); END")
        for index in 0..<127 { XCTAssertEqual(try cache.read(key(index)), payload) }
        for index in 127..<260 { XCTAssertThrowsError(try cache.read(key(index))) }
        XCTAssertEqual(try observer.integer("SELECT count(*) FROM entries WHERE used>1"), 0)
        try observer.execute("DROP TRIGGER reject_cache_touch")
        try cache.flush()
        XCTAssertEqual(try observer.integer("SELECT count(*) FROM entries WHERE used>1"), 128)
    }

    func testFailedWriteRollsBackUsesAndRetainsThemForRetry() throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let cache = TerrainDiskCache(directory: path, byteLimit: 2 << 20)
        let payload = Data([4, 2])
        XCTAssertTrue(try cache.write(payload, key: key(0)))
        let observer = try CacheInspection(path)
        try observer.execute("UPDATE entries SET used=1")
        XCTAssertEqual(try cache.read(key(0)), payload)
        try observer.execute("CREATE TRIGGER reject_cache_insert BEFORE INSERT ON entries BEGIN SELECT RAISE(ABORT,'injected cache failure'); END")
        XCTAssertThrowsError(try cache.write(payload, key: key(1)))
        XCTAssertEqual(try observer.integer("SELECT used FROM entries"), 1)
        XCTAssertNil(try cache.read(key(1)))
        try observer.execute("DROP TRIGGER reject_cache_insert")
        try cache.flush()
        XCTAssertGreaterThan(try observer.integer("SELECT used FROM entries"), 1)
        XCTAssertEqual(try cache.read(key(0)), payload)
    }

    func testDelayedFlushKeepsANewerUseWrittenByAnotherConnection() throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let cache = TerrainDiskCache(directory: path, byteLimit: 2 << 20)
        let payload = Data([4, 2])
        XCTAssertTrue(try cache.write(payload, key: key(0)))
        let observer = try CacheInspection(path)
        XCTAssertEqual(try cache.read(key(0)), payload)
        let newer = Int64.max - 1
        try observer.execute("UPDATE entries SET used=\(newer)")
        try cache.flush()
        XCTAssertEqual(try observer.integer("SELECT used FROM entries"), newer)
    }

    func testUnusedFlushDoesNotCreateFiles() throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let cache = TerrainDiskCache(directory: path, byteLimit: 2 << 20)
        try cache.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    }

    @MainActor func testTerrainCacheFlushIncludesReadRecency() async throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let cache = TerrainCache(directory: path, memoryLimit: 0, diskLimit: 2 << 20)
        let address = ColumnAddress(x: 0, z: 0)
        let packet = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 1, approximateStates: [])
        await cache.offer(packet, key: key(0))
        await cache.flush()
        let observer = try CacheInspection(path)
        try observer.execute("UPDATE entries SET used=1")
        let restored = try await cache.read(key(0), address: address, layerCount: 1)
        XCTAssertNotNil(restored)
        XCTAssertEqual(try observer.integer("SELECT used FROM entries"), 1)
        await cache.flush()
        XCTAssertGreaterThan(try observer.integer("SELECT used FROM entries"), 1)
        let stats = await cache.statistics()
        XCTAssertEqual(stats.diskHits, 1)
        XCTAssertNil(stats.warning)
    }

    private func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("structura-cache-recency-" + UUID().uuidString) }
    private func key(_ value: Int) -> Data { Data([UInt8(value >> 8), UInt8(value & 255)]) }
}

private final class CacheInspection {
    private let database: OpaquePointer

    init(_ directory: URL) throws {
        var pointer: OpaquePointer?
        let status = sqlite3_open_v2(directory.appendingPathComponent("terrain-v1.sqlite").path, &pointer, SQLITE_OPEN_READWRITE, nil)
        guard status == SQLITE_OK, let pointer else {
            if let pointer { sqlite3_close(pointer) }
            throw NSError(domain: "Cache inspection", code: Int(status))
        }
        database = pointer
    }

    deinit { sqlite3_close(database) }

    func execute(_ sql: String) throws {
        let status = sqlite3_exec(database, sql, nil, nil, nil)
        guard status == SQLITE_OK else { throw NSError(domain: "Cache inspection", code: Int(status)) }
    }

    func integer(_ sql: String) throws -> Int64 {
        var query: OpaquePointer?
        let status = sqlite3_prepare_v2(database, sql, -1, &query, nil)
        guard status == SQLITE_OK, let query else { throw NSError(domain: "Cache inspection", code: Int(status)) }
        defer { sqlite3_finalize(query) }
        guard sqlite3_step(query) == SQLITE_ROW else { throw NSError(domain: "Cache inspection", code: 1) }
        return sqlite3_column_int64(query, 0)
    }
}
