import DataUI
import Meshing
import TestSupport
import XCTest

@MainActor final class CatalogPreviewTests: XCTestCase {
    func testOneHoveredModelHasBoundedRotationFramesAndCanReturnToIcons() async throws {
        let materials = try TestResources.materials(),preview = CatalogPreview()
        for (id,kind) in [("minecraft:pig","entity"),("minecraft:diamond_sword","item"),("minecraft:area_effect_cloud","entity")] {
            await preview.load(id,kind: kind,materials: materials)
            XCTAssertEqual(preview.identifier,id)
            XCTAssertEqual(preview.frames.count,72)
            XCTAssertTrue(preview.frames.allSatisfy { $0.width == 64 && $0.height == 64 })
            let first = try XCTUnwrap(preview.frames.first?.dataProvider?.data)
            let quarter = try XCTUnwrap(preview.frames.dropFirst(18).first?.dataProvider?.data)
            XCTAssertNotEqual(first as Data,quarter as Data)
        }
        await preview.load(nil,kind: nil,materials: materials)
        XCTAssertNil(preview.identifier); XCTAssertTrue(preview.frames.isEmpty)
        await preview.load("minecraft:pig",kind: "entity",materials: materials,motion: false)
        XCTAssertEqual(preview.frames.count,1)
        let old = Task { await preview.load("minecraft:cow",kind: "entity",materials: materials) }
        await Task.yield()
        await preview.load(nil,kind: nil,materials: materials)
        await old.value
        XCTAssertNil(preview.identifier); XCTAssertTrue(preview.frames.isEmpty)
    }
}
