import Concurrency
import MapsCore
import Meshing
import Streaming
import WorldModel
import XCTest

final class TerrainCacheAccountingTests: XCTestCase {
    private func unavailableDisk() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: path)
        return path
    }

    private func packet() -> TerrainPacket {
        TerrainPacket(address: .init(x: 0, z: 0), opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
    }

    func testWeatherCapacityIsRejectedByTheMemoryBudgetAndIncludedWhileWriting() async throws {
        let directory = try unavailableDisk()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = TerrainCache(directory: directory, memoryLimit: 1024, diskLimit: 0)
        var value = packet()
        value.weather.reserveCapacity(1024)
        for cell in 0..<256 { value.weather.append(WeatherColumn(x: cell % 16, z: cell / 16, height: 16, temperature: 0.8)) }
        XCTAssertGreaterThanOrEqual(value.residentByteCount, value.weather.capacity * MemoryLayout<WeatherColumn>.stride)
        await cache.offer(value, key: Data([1]))
        let pending = await cache.statistics()
        XCTAssertEqual(pending.memoryBytes, 0)
        if pending.pendingWrites > 0 { XCTAssertGreaterThanOrEqual(pending.pendingBytes, 4096) }
        await cache.flush()
        let result = try await cache.read(Data([1]), address: value.address, layerCount: 1)
        XCTAssertNil(result)
    }

    func testMotionCapacityAlsoParticipatesInTheBudget() async throws {
        let directory = try unavailableDisk()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = TerrainCache(directory: directory, memoryLimit: 1024, diskLimit: 0)
        var value = packet()
        value.billboards.reserveCapacity(128)
        value.billboards.append(EntityBillboard(orientation: .init(mode: .center, yaw: 0, pitch: 0)))
        await cache.offer(value, key: Data([1]))
        let statistics = await cache.statistics()
        XCTAssertEqual(statistics.memoryBytes, 0)
        await cache.flush()
    }

    func testWeatherPacketsEvictOlderResidentsWithoutExceedingTheBudget() async throws {
        let directory = try unavailableDisk()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = TerrainCache(directory: directory, memoryLimit: 8192, diskLimit: 0)
        var value = packet()
        value.weather = (0..<256).map { WeatherColumn(x: $0 % 16, z: $0 / 16, height: 16, temperature: 0.8) }
        await cache.offer(value, key: Data([1]))
        await cache.offer(value, key: Data([2]))
        await cache.flush()
        let oldest = try await cache.read(Data([1]), address: value.address, layerCount: 1)
        let newest = try await cache.read(Data([2]), address: value.address, layerCount: 1)
        XCTAssertNil(oldest)
        XCTAssertEqual(newest?.weather, value.weather)
        let statistics = await cache.statistics()
        XCTAssertLessThanOrEqual(statistics.memoryBytes, 8192)
        XCTAssertGreaterThanOrEqual(statistics.memoryBytes, 4096)
    }

    func testDeepMapObjectHashingRunsOnTheBoundedWorker() async throws {
        var node = NBT.long(91)
        for _ in 0..<511 { node = .compound(["next": node]) }
        let data = node
        let pool = WorkPool(name: "Deep map object", count: 1)
        let value = try await pool.run {
            MapTileKey(state: .air, biome: "minecraft:plains", object: BlockEntity(position: .zero, data: data)).hashValue
        }
        XCTAssertEqual(value, MapTileKey(state: .air, biome: "minecraft:plains", object: BlockEntity(position: .zero, data: data)).hashValue)
    }
}
