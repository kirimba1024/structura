import Assets
import CryptoKit
import FileIO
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

final class CacheTests: XCTestCase {
    func testEmptyCompressedRecordThrowsBeforeDecompression() {
        var record = Data("STQ5".utf8)
        record.append(1)
        record.appendLittleEndian(UInt32(4))
        record.append(contentsOf: SHA256.hash(data: record))
        XCTAssertThrowsError(try TerrainPacketCodec.decode(record, address: address, layerCount: 1))
    }

    func testConcurrentDiskReloadsAndMemoryEvictionPreserveEveryPacket() async throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let disk = TerrainDiskCache(directory: path, byteLimit: 2 << 20)
        let value = packet()
        let record = try XCTUnwrap(TerrainPacketCodec.encode(value))
        let keys = (0..<64).map { key("flight-\($0)") }
        for id in keys { XCTAssertTrue(try disk.write(record, key: id)) }
        let cache = TerrainCache(directory: path, memoryLimit: 1536, diskLimit: 2 << 20)
        let address = address
        for _ in 0..<3 {
            try await withThrowingTaskGroup(of: TerrainPacket.self) { group in
                for id in keys {
                    group.addTask {
                        let restored = try await cache.read(id, address: address, layerCount: 1)
                        return try XCTUnwrap(restored)
                    }
                }
                for try await restored in group { same(value, restored) }
            }
        }
        let stats = await cache.statistics()
        XCTAssertEqual(stats.diskHits + stats.memoryHits, 192)
        XCTAssertGreaterThan(stats.diskHits, 150)
        XCTAssertGreaterThan(stats.memoryBytes, 0)
        XCTAssertLessThanOrEqual(stats.memoryBytes, 1536)
        XCTAssertNil(stats.warning)
        await cache.stop()
    }

    func testOverlayHeavySceneStaysWithinMemoryBudgetAndCanBeLoadedAgain() async throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let cache = TerrainCache(directory: path, memoryLimit: 1024)
        var value = packet()
        value.overlays = Array(repeating: try XCTUnwrap(value.opaque.first), count: 256)
        let id = key("overlay-heavy")
        await cache.offer(value, key: id)
        await cache.flush()
        let before = await cache.statistics()
        XCTAssertEqual(before.memoryBytes, 0)
        XCTAssertNil(before.warning)
        let restored = try await cache.read(id, address: address, layerCount: 1)
        XCTAssertEqual(restored?.overlays.count, 256)
        let after = await cache.statistics()
        XCTAssertEqual(after.memoryBytes, 0)
        XCTAssertEqual(after.diskHits, 1)
    }

    private let address = ColumnAddress(x: 0, z: 0)
    private var materials: MaterialLibrary {
        MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0, "glass": 0])
    }
    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("structura-cache-test-\(UUID().uuidString)")
    }
    private func key(_ value: String) -> Data { Data(SHA256.hash(data: Data(value.utf8))) }
    private func packet() -> TerrainPacket {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let page = SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 123)
        return TerrainMesher.build(column, neighbors: [:], materials: materials)
    }
    private func same(_ a: TerrainPacket, _ b: TerrainPacket, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.address, b.address, file: file, line: line)
        XCTAssertEqual(a.sourceFingerprint, b.sourceFingerprint, file: file, line: line)
        XCTAssertEqual(a.minimumY, b.minimumY, file: file, line: line)
        XCTAssertEqual(a.maximumY, b.maximumY, file: file, line: line)
        XCTAssertEqual(a.approximateStates, b.approximateStates, file: file, line: line)
        func bytes(_ quads: [TerrainQuad]) -> Data { quads.withUnsafeBytes { Data($0) } }
        XCTAssertEqual(bytes(a.opaque), bytes(b.opaque), file: file, line: line)
        XCTAssertEqual(bytes(a.translucent), bytes(b.translucent), file: file, line: line)
    }

    func testPersistentWarmOpenSkipsDecodeAndMesh() async throws {
        let world = try makeTestWorld()
        let path = directory()
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: path)
        }
        let cold = TerrainProducts(world: world, materials: materials, cache: TerrainCache(directory: path))
        let firstValue = try await cold.prepare(address)
        let first = try XCTUnwrap(firstValue)
        await cold.finish()
        let built = await cold.statistics()
        XCTAssertEqual(built.meshBuilds, 1)
        XCTAssertEqual(built.decodes, 1)
        XCTAssertEqual(built.cache?.writes, 1)
        XCTAssertNil(built.cache?.warning)
        let warm = TerrainProducts(world: world, materials: materials, cache: TerrainCache(directory: path))
        let restoredValue = try await warm.prepare(address)
        let restored = try XCTUnwrap(restoredValue)
        let reused = await warm.statistics()
        XCTAssertTrue(restored.reused)
        same(first.packet, restored.packet)
        XCTAssertEqual(reused.decodes, 0)
        XCTAssertEqual(reused.meshBuilds, 0)
        XCTAssertEqual(reused.cache?.diskHits, 1)
        let againValue = try await warm.prepare(address)
        let again = try XCTUnwrap(againValue)
        XCTAssertTrue(again.reused)
        let stats = await warm.statistics()
        XCTAssertEqual(stats.cache?.memoryHits, 1)
    }

    func testChangedSourceWithSameSizeAndTimestampIsNotReused() async throws {
        let world = try makeTestWorld()
        let path = directory()
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: path)
        }
        let cold = TerrainProducts(world: world, materials: materials, cache: TerrainCache(directory: path))
        let firstValue = try await cold.prepare(address)
        let first = try XCTUnwrap(firstValue)
        await cold.finish()
        let region = world.appendingPathComponent("region/r.0.0.mca")
        let attributes = try FileManager.default.attributesOfItem(atPath: region.path)
        var data = try Data(contentsOf: region)
        let range = try XCTUnwrap(data.range(of: Data("minecraft:stone".utf8)))
        data.replaceSubrange(range, with: Data("minecraft:glass".utf8))
        try data.write(to: region)
        try FileManager.default.setAttributes([.modificationDate: attributes[.modificationDate]!], ofItemAtPath: region.path)
        let reopened = TerrainProducts(world: world, materials: materials, cache: TerrainCache(directory: path))
        let changedValue = try await reopened.prepare(address)
        let changed = try XCTUnwrap(changedValue)
        await reopened.finish()
        XCTAssertFalse(changed.reused)
        XCTAssertNotEqual(first.packet.sourceFingerprint, changed.packet.sourceFingerprint)
        let stats = await reopened.statistics()
        XCTAssertEqual(stats.meshBuilds, 1)
    }

    func testReceiptIncludesHaloPresenceContentsWorldAndResources() {
        let source = ChunkSource(compression: 3, payload: Data([1, 2, 3]))
        let other = ChunkSource(compression: 3, payload: Data([1, 2, 4]))
        let base = TerrainInputs(address: address, source: source, neighbors: [:])
        let halo = TerrainInputs(address: address, source: source, neighbors: [address.offset(1, 0): source])
        let changed = TerrainInputs(address: address, source: source, neighbors: [address.offset(1, 0): other])
        let w = Data("world".utf8)
        let m = materials.fingerprint
        XCTAssertNotEqual(base.key(world: w, materials: m), halo.key(world: w, materials: m))
        XCTAssertNotEqual(halo.key(world: w, materials: m), changed.key(world: w, materials: m))
        XCTAssertNotEqual(base.key(world: w, materials: m), base.key(world: Data("other".utf8), materials: m))
        let newMaterials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [1, 2, 3, 4])], layers: ["stone": 0])
        XCTAssertNotEqual(base.key(world: w, materials: m), base.key(world: w, materials: newMaterials.fingerprint))
        XCTAssertNotEqual(source.digest, ChunkSource(compression: 2, payload: source.payload).digest)
    }

    func testCorruptRecordIsRemovedWithoutLosingOtherRecords() async throws {
        let path = directory()
        defer { try? FileManager.default.removeItem(at: path) }
        let disk = TerrainDiskCache(directory: path, byteLimit: 2 << 20)
        let good = key("good")
        let bad = key("bad")
        let value = packet()
        _ = try disk.write(XCTUnwrap(TerrainPacketCodec.encode(value)), key: good)
        _ = try disk.write(Data([1, 2, 3]), key: bad)
        let cache = TerrainCache(directory: path, memoryLimit: 0, diskLimit: 2 << 20)
        let invalid = try await cache.read(bad, address: address, layerCount: 1)
        XCTAssertNil(invalid)
        XCTAssertNil(try disk.read(bad))
        let validValue = try await cache.read(good, address: address, layerCount: 1)
        let valid = try XCTUnwrap(validValue)
        same(value, valid)
        let stats = await cache.statistics()
        XCTAssertEqual(stats.corruptRecords, 1)
        XCTAssertNil(stats.warning)
    }

    func testCodecRejectsDamageWrongAddressAndUnknownTexture() throws {
        let record = try XCTUnwrap(TerrainPacketCodec.encode(packet()))
        same(packet(), try TerrainPacketCodec.decode(record, address: address, layerCount: 1))
        var damage = record
        damage[9] ^= 1
        XCTAssertThrowsError(try TerrainPacketCodec.decode(damage, address: address, layerCount: 1))
        XCTAssertThrowsError(try TerrainPacketCodec.decode(record, address: address.offset(1, 0), layerCount: 1))
        XCTAssertThrowsError(try TerrainPacketCodec.decode(record, address: address, layerCount: 0))
        XCTAssertThrowsError(try TerrainPacketCodec.decode(Data(record.prefix(10)), address: address, layerCount: 1))
    }

    func testSavedCornerLightAndPrecipitationSurvivePersistentCacheRoundTrip() throws {
        var value = packet()
        let quad = try XCTUnwrap(value.opaque.first)
        value.overlays = [TerrainQuad(position: quad.position, surface: quad.surface, tint: quad.tint, shape: quad.shape, light: 0xf9e8_d7c6)]
        value.weather = [WeatherColumn(x: 15, z: 3, height: 192, temperature: 0.2, altitudeNoise: -3.7)]
        let record = try XCTUnwrap(TerrainPacketCodec.encode(value))
        let restored = try TerrainPacketCodec.decode(record, address: address, layerCount: 1)
        same(value, restored)
        XCTAssertEqual(restored.overlays.first?.savedLight, 0xf9e8_d7c6)
        XCTAssertEqual(restored.weather, value.weather)
    }

    func testSavedLightAndEntityMarkersKeepTheirPersistentRepresentation() throws {
        var value = packet()
        value.issues.insert(TerrainPacket.missingSavedLightIssue)
        value.approximateStates.insert(MeshApproximation.entity("example:creature"))
        let record = try XCTUnwrap(TerrainPacketCodec.encode(value))
        let restored = try TerrainPacketCodec.decode(record, address: address, layerCount: 1)
        XCTAssertTrue(restored.missingSavedLight)
        XCTAssertEqual(
            restored.issues,
            ["Saved lighting is unavailable or invalidated in some chunks. These blocks use editor lighting; Structura never calculates light."])
        XCTAssertTrue(restored.approximateStates.contains("Entity: example:creature"))
        value.issues = ["Saved lighting is unavailable in an unrelated diagnostic"]
        XCTAssertFalse(value.missingSavedLight)
    }

    func testDiskBudgetEvictsOldestAndSurvivesReopen() throws {
        let path = directory()
        let limit = 1 << 20
        defer { try? FileManager.default.removeItem(at: path) }
        let disk = TerrainDiskCache(directory: path, byteLimit: limit)
        let payload = Data(repeating: 42, count: 32768)
        for i in 0..<40 { XCTAssertTrue(try disk.write(payload, key: key(String(i)))) }
        XCTAssertNil(try disk.read(key("0")))
        XCTAssertEqual(try disk.read(key("39")), payload)
        let reopened = TerrainDiskCache(directory: path, byteLimit: limit)
        XCTAssertEqual(try reopened.read(key("39")), payload)
        let files = try FileManager.default.contentsOfDirectory(at: path, includingPropertiesForKeys: [.fileSizeKey])
        let bytes = try files.reduce(0) { try $0 + ($1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        XCTAssertLessThanOrEqual(bytes, limit)
    }

    func testUnavailableCacheDoesNotPreventGeometryAndMemoryIsBounded() async throws {
        let world = try makeTestWorld()
        let path = directory()
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: path)
        }
        try Data([1]).write(to: path)
        let cache = TerrainCache(directory: path, memoryLimit: 1)
        let products = TerrainProducts(world: world, materials: materials, cache: cache)
        let result = try await products.prepare(address)
        XCTAssertNotNil(result)
        await products.finish()
        let stats = await products.statistics()
        XCTAssertEqual(stats.meshBuilds, 1)
        XCTAssertNotNil(stats.cache?.warning)
        XCTAssertEqual(stats.cache?.memoryBytes, 0)
        XCTAssertEqual(stats.cache?.pendingWrites, 0)
    }
}
