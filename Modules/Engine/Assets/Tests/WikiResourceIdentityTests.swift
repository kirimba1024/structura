import XCTest

@testable import Assets

final class WikiResourceIdentityTests: XCTestCase {
    func testExactPlantAndSoilDescriptionsDoNotBecomeFamilyInstructions() throws {
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        for (id, phrase) in [("fern", "fern-shaped"), ("grass_block", "grassy top"), ("dead_bush", "dry")] {
            for kind in [WikiSchema.Kind.block, .item] {
                let page = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:" + id, kind: kind)))
                XCTAssertTrue(page.summary?.lowercased().contains(phrase) == true, id)
                XCTAssertNotEqual(page.summary, page.overview)
                XCTAssertNotNil(page.overview)
                XCTAssertEqual(page.preview.resource?.resourceID, "minecraft:" + id)
                XCTAssertEqual(page.preview.resource?.kind, kind)
            }
        }
    }

    func testAllResourceLinksNeedAReasonAndSpawnEggsKeepBothTypedDirections() throws {
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let player = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:player", kind: .entity)))
        XCTAssertTrue(player.related.isEmpty)
        let chicken = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:chicken", kind: .entity)))
        let egg = try XCTUnwrap(chicken.related.first?.resource)
        XCTAssertEqual(egg, .init(resourceID: "minecraft:chicken_spawn_egg", kind: .item))
        let back = try XCTUnwrap(library.page(resource: egg)?.related.first?.resource)
        XCTAssertEqual(back, .init(resourceID: "minecraft:chicken", kind: .entity))
    }
}
