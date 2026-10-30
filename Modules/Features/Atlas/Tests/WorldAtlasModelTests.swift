import Atlas
import Foundation
import TestSupport
import WorldModel
import XCTest

final class WorldAtlasModelTests: XCTestCase {
    func testViewportFitPanAndAnchoredZoomAcrossNegativeCoordinates() {
        let size = SIMD2<Double>(720, 480)
        var viewport = WorldAtlasViewport()
        viewport.fit(bounds: [-3280, -3248, 3759, 3759], size: size)
        XCTAssertEqual(viewport.center, SIMD2(239.5, 255.5))
        XCTAssertGreaterThanOrEqual(viewport.blocksPerPoint * (size.x - 32), 7040)
        XCTAssertGreaterThanOrEqual(viewport.blocksPerPoint * (size.y - 32), 7008)
        let pointer = SIMD2<Double>(112, 75)
        let world = viewport.world(at: pointer, size: size)
        viewport.zoom(2, at: pointer, size: size)
        XCTAssertEqual(viewport.world(at: pointer, size: size).x, world.x, accuracy: 1e-8)
        XCTAssertEqual(viewport.world(at: pointer, size: size).y, world.y, accuracy: 1e-8)
        let old = viewport.center
        let scale = viewport.blocksPerPoint
        viewport.pan(SIMD2(13, -17))
        XCTAssertEqual(viewport.center, old - SIMD2(13, -17) * scale)
        let saved = viewport
        viewport.zoom(.infinity, at: pointer, size: size)
        viewport.zoom(2, at: SIMD2(.nan, 0), size: size)
        viewport.fit(bounds: [0, 0, 15, 15], size: SIMD2(.infinity, 480))
        viewport.pan(SIMD2(.nan, 0))
        XCTAssertEqual(viewport, saved)
    }

    func testFullTerrainFingerprintIsReadOnlyAndDetectsSameSizeSameDateChanges() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let bytes = try Data(contentsOf: file)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let first = try WorldAtlasSource.read(world: world)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(first, try WorldAtlasSource.read(world: world))
        var changed = bytes
        changed[4096] ^= 1
        try changed.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: try XCTUnwrap(attributes[.modificationDate])], ofItemAtPath: file.path)
        let second = try WorldAtlasSource.read(world: world)
        XCTAssertNotEqual(first.fingerprint, second.fingerprint)
        XCTAssertEqual(first.bytes, second.bytes)
        XCTAssertThrowsError(try WorldAtlasSource.read(world: world, check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testCacheCannotOverlapWorldOrClientEvenThroughSymlinks() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let client = world.appendingPathComponent("client.jar")
        XCTAssertThrowsError(try WorldAtlasRequest(world: world, client: client, cache: world.appendingPathComponent("atlas")).validate())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let link = root.appendingPathComponent("world")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: world)
        XCTAssertThrowsError(try WorldAtlasRequest(world: world, client: client, cache: link.appendingPathComponent("atlas")).validate())
        XCTAssertNoThrow(try WorldAtlasRequest(world: world, client: client, cache: root.appendingPathComponent("atlas")).validate())
    }
}
