import Assets
import Formats
import TestSupport
import Voxel
import WorldModel
import XCTest

final class ResourceTagIsolationTests: XCTestCase {
    func testTagsAndTagSearchKeepTheirRegistryWhenIdentifiersMatch() throws {
        let guide = try guide()
        let entry = try XCTUnwrap(guide.entry("example:tile"))
        XCTAssertEqual(entry.tags(for: "block"), ["minecraft:dirt"])
        XCTAssertEqual(entry.tags(for: "item"), ["minecraft:flowers"])
        XCTAssertEqual(entry.tags(for: "entity"), ["minecraft:logs"])
        XCTAssertTrue(guide.search("#flowers", kind: "block").allSatisfy { $0.id != entry.id })
        XCTAssertEqual(guide.search("#flowers", kind: "item").map(\.id), [entry.id])
        XCTAssertEqual(guide.search("#logs", kind: "entity").map(\.id), [entry.id])
        XCTAssertTrue(guide.search("#flowers").contains { $0.id == entry.id })
    }

    func testItemAndEntityTagsCannotTurnABlockIntoFoliageOrWood() throws {
        let guide = try guide()
        let tile = BlockState(name: "example:tile", properties: [:])
        let plant = BlockState(name: "example:plant", properties: [:])
        let traits = BlockTraits(tile, guide: guide)
        XCTAssertTrue(traits.ground)
        XCTAssertFalse(traits.foliage)
        XCTAssertFalse(traits.wood)
        let source = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [tile, plant], indices: [0, 1], objects: [])
        let result = try FoliageCleanup.build(source, guide: guide)
        XCTAssertEqual(result.removed, 1)
        XCTAssertEqual(result.value.state(.zero), tile)
        XCTAssertEqual(result.value.state(BlockPosition(x: 1, y: 0, z: 0)), .air)
    }

    func testMaterialFingerprintIncludesBlockTagsWithoutReferenceTextOrOtherRegistryTags() {
        func fingerprint(block: [String], item: [String], description: String) -> Data {
            let entry = ResourceGuide.Entry(
                id: "example:tile", name: "Tile", kinds: ["block", "item"], description: description, tags: [], properties: [:],
                kindTags: ["block": block, "item": item])
            return MaterialLibrary(textures: [], layers: [:], guide: ResourceGuide(entries: [entry])).fingerprint
        }
        let original = fingerprint(block: ["minecraft:dirt"], item: [], description: "")
        XCTAssertNotEqual(original, fingerprint(block: ["minecraft:flowers"], item: [], description: ""))
        XCTAssertEqual(original, fingerprint(block: ["minecraft:dirt"], item: ["minecraft:flowers"], description: "Updated reference"))
    }

    private func guide() throws -> ResourceGuide {
        let archive = try TestResources.archive([
            (
                "assets/example/lang/en_us.json",
                Data(#"{"block.example.tile":"Tile","item.example.tile":"Tile item","entity.example.tile":"Tile entity"}"#.utf8)
            ),
            ("assets/example/blockstates/tile.json", Data("{}".utf8)),
            ("assets/example/models/item/tile.json", Data("{}".utf8)),
            ("assets/example/blockstates/plant.json", Data("{}".utf8)),
            ("data/minecraft/tags/block/dirt.json", Data(#"{"values":["example:tile"]}"#.utf8)),
            ("data/minecraft/tags/block/flowers.json", Data(#"{"values":["example:plant"]}"#.utf8)),
            ("data/minecraft/tags/item/flowers.json", Data(#"{"values":["example:tile"]}"#.utf8)),
            ("data/minecraft/tags/entity_type/logs.json", Data(#"{"values":["example:tile"]}"#.utf8)),
        ])
        return try ResourceGuide.load(archive)
    }
}
