import MapsCore
import Meshing
import Streaming
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapSurfaceRetentionTests: XCTestCase {
    private let address = ColumnAddress(x: 0, z: 0)
    private let signature = MapSurfaceSource.Signature(digest: Data([1]), entities: Data([2]), version: DocumentColumnVersion())

    private func tile(at address: ColumnAddress) -> MapOverviewColumn {
        MapOverviewColumn(
            address: address, sections: [:], surface: [UInt32](repeating: 0xff96_785a, count: 256),
            heights: [Int32](repeating: 15, count: 256))
    }

    func testDormantTileRequiresMatchingTerrainEntitiesAndDocumentBeforeRestoringItsVersion() throws {
        var cache = MapSurfaceRetention()
        let entity = WorldEntity(id: "minecraft:pig", position: SIMD3(8, 17, 8), yaw: 0, data: .compound(["id": .string("minecraft:pig")]))
        XCTAssertTrue(cache.record(tile(at: address), revision: 7, signature: signature, entities: [entity]))
        XCTAssertTrue(cache.restrict { _ in false })
        XCTAssertTrue(cache.snapshots.isEmpty)
        let changed = [
            MapSurfaceSource.Signature(digest: Data([3]), entities: signature.entities, version: signature.version),
            MapSurfaceSource.Signature(digest: signature.digest, entities: nil, version: signature.version),
            MapSurfaceSource.Signature(
                digest: signature.digest, entities: signature.entities,
                version: DocumentColumnVersion(pages: [0: Data([4])])),
        ]
        for signature in changed { XCTAssertNil(cache.reusable(at: address, signature: signature)) }
        let retained = try XCTUnwrap(cache.reusable(at: address, signature: signature))
        XCTAssertEqual(retained.entities.map(\.id), ["minecraft:pig"])
        XCTAssertTrue(cache.restore(retained))
        XCTAssertEqual(cache.snapshots[address]?.revision, 7)
        XCTAssertEqual(cache.statistics.hits, 1)
        _ = cache.record(tile(at: address), revision: 8, signature: signature, entities: [], entityVersion: .known(3700))
        _ = cache.restrict { _ in false }
        let empty = try XCTUnwrap(cache.reusable(at: address, signature: signature))
        XCTAssertTrue(empty.entities.isEmpty)
        XCTAssertEqual(empty.entityVersion, .known(3700))
        _ = cache.restore(empty)
        XCTAssertEqual(cache.reusable(at: address, signature: signature)?.entityVersion, .known(3700))
    }

    func testActiveAndDormantTilesShareOneBudgetAndEvictDormantTilesBeforeCurrentCoverage() {
        let limit = (tile(at: address).byteCount + 256 + RecencyOrder<ColumnAddress>.entryBytes) * 2
        var cache = MapSurfaceRetention(byteLimit: limit)
        for x in 0..<2 {
            XCTAssertTrue(cache.record(tile(at: address.offset(x, 0)), revision: UInt64(x + 1), signature: signature, entities: []))
        }
        _ = cache.restrict { $0 == self.address }
        XCTAssertTrue(cache.record(tile(at: address.offset(2, 0)), revision: 3, signature: signature, entities: []))
        XCTAssertNil(cache.reusable(at: address.offset(1, 0), signature: signature))
        XCTAssertEqual(Set(cache.snapshots.keys), [address, address.offset(2, 0)])
        XCTAssertEqual(cache.statistics.evictions, 1)
        XCTAssertLessThanOrEqual(cache.statistics.bytes, limit)
        cache.clear()
        XCTAssertEqual(cache.statistics.entries, 0)
        XCTAssertEqual(cache.statistics.bytes, 0)
    }

    func testInvalidationPreservesTheDisplayedTileUntilReplacementButDiscardsDormantTiles() {
        var cache = MapSurfaceRetention()
        _ = cache.record(tile(at: address), revision: 1, signature: signature, entities: [])
        _ = cache.record(tile(at: address.offset(1, 0)), revision: 2, signature: signature, entities: [])
        _ = cache.restrict { $0 == self.address }
        cache.invalidate(nil)
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.snapshots[address]?.revision, 1)
        XCTAssertNil(cache.reusable(at: address, signature: signature))
        XCTAssertNil(cache.reusable(at: address.offset(1, 0), signature: signature))
        _ = cache.restrict { _ in false }
        XCTAssertEqual(cache.statistics.entries, 0)
        XCTAssertEqual(cache.statistics.bytes, 0)
    }
}
