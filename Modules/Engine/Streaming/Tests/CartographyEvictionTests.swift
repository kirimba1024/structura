import Assets
import Document
import Foundation
import Meshing
import Streaming
import TestSupport
import WorldModel
import XCTest

final class CartographyEvictionTests: XCTestCase {
    func testKnownSideMapColumnsRecoverAfterBothDecodedAndSourceCachesEvictThem() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world,byteLimit: 0,cartographyByteLimit: 0)
        let materials = MaterialLibrary(textures: [],layers: [:])
        let overview = MapOverview(store: store,materials: materials)
        await store.configureCartography(materials: materials,history: overview,view: DocumentView())
        let address = ColumnAddress(x: 0,z: 0)
        let loaded = try await store.read(address)
        let original = try XCTUnwrap(loaded)
        let fingerprints = await store.cartographyFingerprints([address])
        XCTAssertEqual(fingerprints[address],original.fingerprint)
        let cached = await store.cachedColumns([address])
        XCTAssertTrue(cached.isEmpty)
        let before = await store.statistics()
        let recovered = try await store.cartographyColumns([address])
        XCTAssertEqual(recovered[address]?.sections,original.sections)
        let after = await store.statistics()
        XCTAssertGreaterThan(after.reads,before.reads)
        await store.setCartographyCenter(ColumnAddress(x: 1000,z: 1000))
        let outside = try await store.cartographyColumns([address])
        XCTAssertTrue(outside.isEmpty)
        let unknown = await store.cartographyFingerprints([address])
        XCTAssertNil(unknown[address])
        await overview.stop()
    }
}
