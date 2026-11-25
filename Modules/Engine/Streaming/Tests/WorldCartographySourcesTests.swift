import Foundation
import Streaming
import WorldFiles
import WorldModel
import XCTest

final class WorldCartographySourcesTests: XCTestCase {
    private let address = ColumnAddress(x: 0, z: 0)
    private let terrain = ChunkSource(compression: 3, payload: Data([1]))
    private let external = ChunkSource(compression: 3, payload: Data([2]))
    private let entity = WorldEntity(id: "minecraft:pig", position: SIMD3(8, 17, 8), yaw: 0, data: .compound(["id": .string("minecraft:pig")]))

    func testSourceUpgradeAndReplacementKeepOnlyMatchingEntities() throws {
        var cache = WorldCartographySources()
        cache.remember(terrain, entities: external, entitiesLoaded: true, at: address)
        cache.acceptEntities([entity], at: address, terrain: terrain.digest, entities: external.digest, version: .known(3700))
        cache.acceptFingerprint(7, at: address, terrain: terrain.digest)
        let signature = cache.signature([address])
        cache.remember(terrain, entities: nil, entitiesLoaded: false, at: address)
        XCTAssertEqual(cache[address]?.entities?.digest, external.digest)
        XCTAssertEqual(cache[address]?.entityValues, [entity])
        XCTAssertEqual(cache[address]?.entityVersion, .known(3700))
        XCTAssertEqual(cache[address]?.terrainFingerprint, 7)
        XCTAssertEqual(cache.signature([address]), signature)
        cache.remember(terrain, entities: nil, entitiesLoaded: true, at: address)
        XCTAssertNil(cache[address]?.entities)
        XCTAssertNil(cache[address]?.entityValues)
        XCTAssertNotEqual(cache.signature([address]), signature)
        cache.acceptEntities([entity], at: address, terrain: terrain.digest, entities: external.digest)
        XCTAssertNil(cache[address]?.entityValues)
        cache.acceptEntities([entity], at: address, terrain: terrain.digest, entities: nil)
        let changed = ChunkSource(compression: 3, payload: Data([3]))
        cache.remember(changed, entities: nil, entitiesLoaded: false, at: address)
        XCTAssertNil(cache[address]?.entityValues)
        XCTAssertNil(cache[address]?.entityVersion)
        XCTAssertNil(cache[address]?.terrainFingerprint)
        cache.acceptEntities([entity], at: address, terrain: terrain.digest, entities: nil)
        XCTAssertNil(cache[address]?.entityValues)
    }

    func testByteBudgetIncludesEntitiesAndEvictionRemovesTheirMetadata() throws {
        let limit = 259 + entity.data.byteCount + RecencyOrder<ColumnAddress>.entryBytes * 2
        var cache = WorldCartographySources(byteLimit: limit)
        cache.remember(terrain, entities: external, entitiesLoaded: true, at: address)
        cache.acceptEntities([entity], at: address, terrain: terrain.digest, entities: external.digest)
        let first = try XCTUnwrap(cache[address])
        XCTAssertEqual(first.bytes, 130 + entity.data.byteCount + RecencyOrder<ColumnAddress>.entryBytes)
        XCTAssertEqual(cache.bytes, first.bytes)
        cache.remember(terrain, entities: nil, entitiesLoaded: true, at: address.offset(1, 0))
        cache.remember(terrain, entities: nil, entitiesLoaded: true, at: address.offset(2, 0))
        XCTAssertNil(cache[address])
        XCTAssertLessThanOrEqual(cache.bytes, limit)
        cache.remember(terrain, entities: external, entitiesLoaded: true, at: address)
        XCTAssertNil(cache[address]?.entityValues)
    }

    func testCenterAndInvalidationDiscardSourcesAndEntityValuesTogether() {
        var cache = WorldCartographySources()
        let edge = address.offset(TerrainRange.chunks, 0)
        cache.remember(terrain, entities: external, entitiesLoaded: true, at: address)
        cache.acceptEntities([entity], at: address, terrain: terrain.digest, entities: external.digest)
        cache.remember(terrain, entities: nil, entitiesLoaded: true, at: edge)
        cache.remember(terrain, entities: nil, entitiesLoaded: true, at: edge.offset(3, 0))
        XCTAssertEqual(cache.count, 2)
        cache.setCenter(edge.offset(3, 0))
        XCTAssertNil(cache[address])
        XCTAssertNotNil(cache[edge])
        cache.invalidate([edge])
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.bytes, 0)
        cache.remember(terrain, entities: nil, entitiesLoaded: true, at: edge)
        cache.invalidate(nil)
        XCTAssertEqual(cache.bytes, 0)
        XCTAssertNil(cache[edge])
    }
}
