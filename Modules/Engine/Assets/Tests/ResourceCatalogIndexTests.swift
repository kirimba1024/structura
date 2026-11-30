import Formats
import TestSupport
import XCTest

@testable import Assets

final class ResourceCatalogIndexTests: XCTestCase {
    func testMaterialChoicesUseTheEditCatalogWithNewerClientResources() throws {
        let client = MinecraftClient.jar("26.3")
        guard FileManager.default.fileExists(atPath: client.path) else { throw XCTSkip("Installed client 26.3 is unavailable") }
        let guide = try ResourceGuide.load(ZipArchive(url: client))
        let paleOak = "minecraft:pale_oak_planks"
        XCTAssertTrue(guide.search(paleOak, kind: "block").contains { $0.id == paleOak })

        for requirement in [BlockMaterialRequirement.block, .solid] {
            let browser = ResourceCatalogIndex(guide: guide, kind: "block", catalog: nil, accepts: { requirement.accepts($0.id) })
            XCTAssertFalse(browser.search("").entries.contains { $0.id == paleOak })
            XCTAssertTrue(browser.search("stone").entries.contains { $0.id == "minecraft:stone" })
            XCTAssertFalse(guide.search(paleOak, kind: "block", accepts: { requirement.accepts($0.id) }).contains { $0.id == paleOak })
            XCTAssertEqual(
                requirement.unavailableReason(for: paleOak), "Unknown block in the Minecraft 1.21.1 catalog: minecraft:pale_oak_planks")
        }
        XCTAssertFalse(BlockMaterialRequirement.solid.accepts("minecraft:air"))
        XCTAssertTrue(BlockMaterialRequirement.block.accepts("minecraft:air"))
    }

    func testPlacedVariantsFollowTheirNativeItemsInOneCompleteBlockCatalog() throws {
        let guide = try XCTUnwrap(TestResources.java1211Materials().guide)
        let profile = try XCTUnwrap(CreativeCatalog.bundled(version: "1.21.1"))
        let catalog = ResourceCatalogIndex(guide: guide, kind: "block", catalog: profile)
        let blocks = Set(guide.entries.filter { $0.kinds.contains("block") }.map(\.id))
        let ids = catalog.search("").entries.map(\.id)
        XCTAssertEqual(Set(ids), blocks)
        XCTAssertEqual(ids.count, blocks.count)
        for (first, variant) in [
            ("oak_sign", "oak_wall_sign"),
            ("cauldron", "lava_cauldron"),
            ("redstone_torch", "redstone_wall_torch"),
        ] {
            XCTAssertEqual(ids[try XCTUnwrap(ids.firstIndex(of: "minecraft:" + first)) + 1], "minecraft:" + variant)
        }
        XCTAssertTrue(["air", "cave_air", "void_air", "water", "lava", "petrified_oak_slab", "carrots"].allSatisfy { blocks.contains("minecraft:" + $0) })
        let items = ResourceCatalogIndex(guide: guide, kind: "item", catalog: profile).search("").entries.map(\.id)
        XCTAssertEqual(Array(items.prefix(profile.search.count)), profile.search)
    }

    func testEveryPreparedCreativeItemHasAResourceInItsOwnClient() throws {
        for version in ["1.21.1", "26.3"] {
            let client = MinecraftClient.jar(version)
            guard FileManager.default.fileExists(atPath: client.path) else { throw XCTSkip("Installed client \(version) is unavailable") }
            let guide = try ResourceGuide.load(ZipArchive(url: client))
            let profile = try XCTUnwrap(CreativeCatalog.bundled(version: version))
            let catalog = ResourceCatalogIndex(guide: guide, kind: "item", catalog: profile)
            let items = catalog.search("").entries.map(\.id)
            XCTAssertEqual(Array(items.prefix(profile.search.count)), profile.search, version)
            XCTAssertEqual(Set(items), Set(guide.entries.filter { $0.kinds.contains("item") }.map(\.id)))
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
            XCTAssertEqual(Set(catalog.search("").entries.map(\.id)), Set(guide.entries.filter { $0.kinds.contains(kind) }.map(\.id)), kind)
            XCTAssertEqual(catalog.search("example:beam").entries.first?.id, "example:beam")
            XCTAssertEqual(catalog.search("example:beam").kind, kind)
        }
        let blocks = ResourceCatalogIndex(guide: guide, kind: "block", catalog: profile, accepts: { $0.id != "example:beam" })
        XCTAssertEqual(blocks.search("").entries.map(\.id), ["example:wall_sign", "minecraft:stone"])
        XCTAssertTrue(blocks.search("beam").entries.isEmpty)
        let unknown = ResourceCatalogIndex(guide: guide, kind: "block", catalog: nil)
        XCTAssertEqual(Set(unknown.search("").entries.map(\.id)), ["minecraft:stone", "example:beam", "example:wall_sign"])
    }
}
