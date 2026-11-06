import Formats
import TestSupport
import XCTest

@testable import Assets

final class ResourceCatalogIndexTests: XCTestCase {
    func testPlacedVariantsFollowTheirNativeItemsWithoutLosingAnyBlock() throws {
        let guide = try XCTUnwrap(TestResources.java1211Materials().guide)
        let profile = try XCTUnwrap(CreativeCatalog.bundled(version: "1.21.1"))
        let catalog = ResourceCatalogIndex(guide: guide, kind: "block", catalog: profile)
        let blocks = Set(guide.entries.filter { $0.kinds.contains("block") }.map(\.id))
        XCTAssertEqual(Set(catalog.tabs.flatMap(\.entries)), blocks)
        XCTAssertEqual(Set(catalog.search("", category: nil).entries.map(\.id)), blocks)
        let native = Set(profile.tabs.flatMap(\.entries))
        let moved = blocks.subtracting(native).filter { profile.blockItems?[$0].map(native.contains) == true }
        XCTAssertEqual(moved.count, 75)
        for id in moved {
            let item = try XCTUnwrap(profile.blockItems?[id])
            XCTAssertEqual(catalog.tabs.filter { $0.entries.contains(id) }.map(\.id), profile.tabs.filter { $0.entries.contains(item) }.map(\.id), id)
        }
        for (tab, first, variant) in [
            ("functional_blocks", "oak_sign", "oak_wall_sign"),
            ("functional_blocks", "cauldron", "lava_cauldron"),
            ("redstone_blocks", "redstone_torch", "redstone_wall_torch"),
        ] {
            let ids = catalog.search("", category: "minecraft:" + tab).entries.map(\.id)
            XCTAssertEqual(ids[try XCTUnwrap(ids.firstIndex(of: "minecraft:" + first)) + 1], "minecraft:" + variant)
        }
        XCTAssertTrue(catalog.search("", category: "minecraft:food_and_drinks").entries.contains { $0.id == "minecraft:carrots" })
        let other = Set(catalog.search("", category: "structura:other").entries.map(\.id))
        XCTAssertEqual(other.count, 74)
        XCTAssertTrue(["air", "cave_air", "void_air", "water", "lava", "petrified_oak_slab"].allSatisfy { other.contains("minecraft:" + $0) })
        let items = ResourceCatalogIndex(guide: guide, kind: "item", catalog: profile)
        for (actual, expected) in zip(items.tabs, profile.tabs) {
            XCTAssertEqual(actual.entries, expected.entries)
        }
    }

    func testEveryPreparedCreativeItemHasAResourceInItsOwnClient() throws {
        for version in ["1.21.1", "26.3"] {
            let client = MinecraftClient.jar(version)
            guard FileManager.default.fileExists(atPath: client.path) else { throw XCTSkip("Installed client \(version) is unavailable") }
            let guide = try ResourceGuide.load(ZipArchive(url: client))
            let profile = try XCTUnwrap(CreativeCatalog.bundled(version: version))
            let catalog = ResourceCatalogIndex(guide: guide, kind: "item", catalog: profile)
            let items = Set(catalog.search("", category: nil).entries.map(\.id))
            XCTAssertTrue(Set(profile.search).subtracting(items).isEmpty, version)
            for tab in profile.tabs {
                XCTAssertEqual(catalog.search("", category: tab.id).entries.map(\.id), tab.entries, version + " " + tab.id)
            }
        }
    }

    func testResourceKindAndNamespaceSurviveOverlappingRegistriesAndMissingCreativeMetadata() {
        let guide = ResourceGuide(entries: [
            .init(id: "example:beam", name: "Beam", kinds: ["block", "item", "entity"], description: "", tags: [], properties: [:]),
            .init(id: "example:sign", name: "Sign", kinds: ["item"], description: "", tags: [], properties: [:]),
            .init(id: "example:wall_sign", name: "Wall Sign", kinds: ["block"], description: "", tags: [], properties: [:]),
            .init(id: "minecraft:stone", name: "Stone", kinds: ["block", "item"], description: "", tags: [], properties: [:]),
        ])
        let profile = CreativeCatalog(
            version: "fixture", tabs: [.init(id: "example:wood", name: "Woodwork", icon: "example:sign", entries: ["example:sign"])],
            search: ["example:sign"], blockItems: ["example:wall_sign": "example:sign"])
        for kind in ["block", "item", "entity"] {
            let catalog = ResourceCatalogIndex(guide: guide, kind: kind, catalog: profile)
            XCTAssertEqual(Set(catalog.tabs.flatMap(\.entries)), Set(guide.entries.filter { $0.kinds.contains(kind) }.map(\.id)), kind)
            XCTAssertEqual(catalog.search("example:beam", category: nil).entries.first?.id, "example:beam")
            XCTAssertEqual(catalog.search("example:beam", category: nil).kind, kind)
        }
        let blocks = ResourceCatalogIndex(guide: guide, kind: "block", catalog: profile, accepts: { $0.id != "example:beam" })
        XCTAssertFalse(blocks.missingModTabs)
        XCTAssertEqual(blocks.search("", category: "Woodwork").entries.map(\.id), ["example:wall_sign"])
        XCTAssertTrue(blocks.search("beam", category: nil).entries.isEmpty)
        XCTAssertTrue(blocks.search("", category: "missing").entries.isEmpty)
        let unknown = ResourceCatalogIndex(guide: guide, kind: "block", catalog: nil)
        XCTAssertEqual(Set(unknown.search("", category: "structura:other").entries.map(\.id)), ["minecraft:stone", "example:beam", "example:wall_sign"])
        XCTAssertTrue(unknown.missingModTabs)
    }
}
