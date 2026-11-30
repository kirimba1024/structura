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

        let eggs = try XCTUnwrap(library.article("minecraft:topic/spawn_eggs"))
        XCTAssertEqual(eggs.identity.resources.count, 80)
        var creatures = Set<WikiSchema.Resource>()
        for resource in eggs.identity.resources {
            let itemPage = try XCTUnwrap(library.page(resource: resource))
            let target = try XCTUnwrap(itemPage.related.first?.resource)
            let entityPage = try XCTUnwrap(library.page(resource: target))
            XCTAssertEqual(target.kind, .entity)
            XCTAssertTrue(creatures.insert(target).inserted)
            XCTAssertTrue(itemPage.summary?.contains(entityPage.name) == true)
            XCTAssertEqual(entityPage.related.first?.resource, resource)
        }
        for identifier in ["giant", "illusioner", "player", "arrow"] {
            let page = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:" + identifier, kind: .entity)))
            XCTAssertFalse(page.related.contains { $0.articleID == eggs.identity.articleID })
        }
    }

    func testItemPagesUseExactNamesAndKeepTheSharedBookTitles() throws {
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        for (title, expectedCount) in [("Music Disc", 19), ("Banner Pattern", 8), ("Smithing Template", 19)] {
            let records = library.manifest.bookTargets(title, kind: .item)
            XCTAssertEqual(records.count, expectedCount)
            XCTAssertEqual(Set(records.map(\.name)).count, expectedCount)
        }
        let disc = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:music_disc_13", kind: .item)))
        XCTAssertEqual(disc.name, "Music Disc 13")
    }
}
