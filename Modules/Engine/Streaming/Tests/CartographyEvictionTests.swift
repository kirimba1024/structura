import Assets
import Document
import Foundation
import MapsCore
import Meshing
import TestSupport
import WorldModel
import XCTest

@testable import Streaming

final class CartographyEvictionTests: XCTestCase {
    @MainActor func testReusedSurfaceRestoresSideMapReadinessAfterLeavingTheLocalRadius() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world, byteLimit: 0)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        let address = ColumnAddress(x: 0, z: 0)
        try await store.withTerrainRead(address) { store, read in
            XCTAssertNotNil(read.inputs)
            try await store.prepareCachedCartography(read)
        }
        await overview.waitUntilIdle()
        let before = await overview.statistics()
        await store.setCartographyCenter(.init(x: 1000, z: 1000))
        await store.setCartographyCenter(address)
        try await store.withTerrainRead(address) { store, read in
            XCTAssertNotNil(read.inputs)
            try await store.prepareCachedCartography(read)
        }
        await overview.waitUntilIdle()
        let restored = await overview.statistics()
        let reads = await store.statistics()
        XCTAssertEqual(restored.source.prepared, before.source.prepared)
        let fingerprints = await store.cartographyFingerprints([address])
        XCTAssertNotNil(fingerprints[address])
        var frames: [MapFrame] = []
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frames.append($0) }
        let geometry = MapGeometry(bounds: BlockSelection(.zero, .init(x: 0, y: 15, z: 15)), projection: .east, mode: .slice, plane: 0)
        await map.update(geometry: geometry, view: DocumentView(), revision: 1, includeMarkers: false)
        await map.waitUntilIdle()
        let frame = try XCTUnwrap(frames.last)
        XCTAssertTrue(frame.known?.allSatisfy { $0 == 255 } == true)
        XCTAssertTrue(frame.depths?.contains { $0 >= 0 } == true)
        let after = await store.statistics()
        XCTAssertEqual(after.reads, reads.reads)
        await map.finish()
        await overview.stop()
    }
    @MainActor func testRevisitedRawSourceRestoresSliceAfterItsDecodedCachesWereEvicted() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world, byteLimit: 0)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        let address = ColumnAddress(x: 0, z: 0)
        _ = try await store.read(address)
        var frames: [MapFrame] = []
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frames.append($0) }
        let geometry = MapGeometry(bounds: BlockSelection(.zero, .init(x: 15, y: 15, z: 0)), projection: .north, mode: .slice, plane: 0)
        await map.update(geometry: geometry, view: DocumentView(), revision: 1, includeMarkers: false)
        await map.waitUntilIdle()
        let original = try XCTUnwrap(frames.last)
        XCTAssertTrue(original.known?.allSatisfy { $0 == 255 } == true)
        await store.evictDecodedAndCompressedCartography()
        _ = try await store.source(address)
        let reads = await store.statistics()
        await map.update(geometry: geometry, view: DocumentView(), revision: 2, includeMarkers: false)
        await map.waitUntilIdle()
        let revisited = try XCTUnwrap(frames.last)
        XCTAssertEqual(revisited.revision, 2)
        XCTAssertEqual(revisited.known, original.known)
        XCTAssertEqual(revisited.pixels, original.pixels)
        let after = await store.statistics()
        XCTAssertEqual(after.reads, reads.reads)
        await map.finish()
        await overview.stop()
    }

    func testKnownSideMapColumnsRecoverAfterBothDecodedAndSourceCachesEvictThem() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world, byteLimit: 0, cartographyByteLimit: 0)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        let address = ColumnAddress(x: 0, z: 0)
        let loaded = try await store.read(address)
        let original = try XCTUnwrap(loaded)
        let fingerprints = await store.cartographyFingerprints([address])
        XCTAssertEqual(fingerprints[address], original.fingerprint)
        let cached = await store.cachedColumns([address])
        XCTAssertTrue(cached.isEmpty)
        let before = await store.statistics()
        let recovered = try await store.cartographyColumns([address])
        XCTAssertEqual(recovered[address]?.sections, original.sections)
        let after = await store.statistics()
        XCTAssertGreaterThan(after.reads, before.reads)
        await store.setCartographyCenter(ColumnAddress(x: 1000, z: 1000))
        let outside = try await store.cartographyColumns([address])
        XCTAssertTrue(outside.isEmpty)
        let unknown = await store.cartographyFingerprints([address])
        XCTAssertNil(unknown[address])
        await overview.stop()
    }
}

extension WorldStore {
    fileprivate func evictDecodedAndCompressedCartography() {
        cartographySources = WorldCartographySources()
        mapVolumes.invalidate(nil)
    }
}
