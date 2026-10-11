import Voxel
import Meshing
import WorldModel
import Assets
@testable import WorldModel
import XCTest
@testable import Shell

final class ResourceMeaningTests: XCTestCase {
    func testModNamesDoNotBorrowVanillaTexturesTintOrTransparency() {
        let names = ["grass_block_side","grass_block_top","dirt","water_still","oak_leaves","glass","oak_planks","short_grass"]
        let materials = MaterialLibrary(textures: [TexturePixels(name: "missing",rgba: [255,0,255,255])]+names.map {
            TexturePixels(name: $0,rgba: [255,255,255,255])
        },layers: Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element,UInt16($0.offset+1)) }))
        for name in ["grass_block","water","oak_leaves","glass","oak_stairs","short_grass"] {
            let mod = materials.material(BlockState(name: "mod:"+name,properties: [:]))
            XCTAssertEqual(mod.faces,Array(repeating: 0,count: 6),name)
            XCTAssertEqual(mod.tint,0xffffffff,name); XCTAssertEqual(mod.kind,0,name)
        }
        let vanilla = materials.material(BlockState(name: "minecraft:grass_block",properties: [:]))
        XCTAssertEqual(vanilla.faces,[1,1,3,2,1,1])
        XCTAssertEqual(materials.material(BlockState(name: "minecraft:water",properties: [:])).kind,2)
    }

    func testGuideSearchIncludesPropertiesAndDoesNotInventModWikiLinks() throws {
        let entry = ResourceGuide.Entry(id: "mod:beam",name: "Beam",kinds: ["block"],description: "",tags: [],properties: ["axis":["x","y","z"]])
        let guide = ResourceGuide(entries: [entry])
        XCTAssertEqual(guide.search("axis z").map(\.id),[entry.id])
        XCTAssertNil(entry.wiki)
        XCTAssertEqual(try ResourceGuide.catalog.get().entry("oak_log")?.properties["axis"],["x","y","z"])
    }

    func testGuideKeepsIndividualNotesSeparateFromGroupInformation() throws {
        let archive = try TestResources.archive([
            ("assets/minecraft/lang/en_us.json",Data(#"{"item.minecraft.unknown_test_item":"Unknown Test Item"}"#.utf8)),
            ("data/minecraft/tags/block/logs.json",Data(#"{"values":["minecraft:acacia_log"]}"#.utf8))
        ])
        let guide = try ResourceGuide.load(archive)
        let log = try XCTUnwrap(guide.entry("acacia_log"))
        XCTAssertTrue(log.groupDescription?.contains("axis") == true)
        XCTAssertEqual(log.properties["axis"],["x","y","z"])
        let unknown = try XCTUnwrap(guide.entry("unknown_test_item"))
        XCTAssertTrue(unknown.description.isEmpty); XCTAssertNil(unknown.groupDescription)
        XCTAssertTrue(guide.entries.contains { !$0.description.isEmpty })
    }
}
