import Assets
import Document
import Maps
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapImageCacheTests: XCTestCase {
    func testMapReopeningHasImmediateCoverageAndStyleChangeReplacesCachedPixels() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let maps = MapSession()
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        maps.update(position: SIMD3(8, 60, 8), sideVisible: false)
        await maps.waitUntilIdle()
        let raw = try XCTUnwrap(maps.frame)
        maps.shown = true
        maps.chooseMode(.surface)
        let immediate = try XCTUnwrap(maps.frame)
        XCTAssertTrue(immediate.pixels.contains { $0 != 0 })
        XCTAssertEqual(immediate.renderID, raw.renderID)
        await maps.waitUntilIdle()
        let before = await store.statistics()
        maps.colorStyle = MapColorStyle(coloring: .height, contours: true)
        await maps.waitUntilIdle()
        let colored = try XCTUnwrap(maps.frame)
        XCTAssertEqual(colored.pixels, try maps.colorStyle.pixels(raw, height: .overworld))
        XCTAssertNotEqual(colored.renderID, raw.renderID)
        maps.colorStyle = MapColorStyle()
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.renderID, raw.renderID)
        let after = await store.statistics()
        XCTAssertEqual(after.reads, before.reads)
        XCTAssertEqual(after.decodes, before.decodes)
        await maps.retire().value
        XCTAssertNil(maps.frame)
    }

}
