import TestSupport
import Voxel
import Meshing
import WorldModel
import Assets
@testable import WorldModel
import XCTest

final class ResourceMeaningTests: XCTestCase {
    func testUnknownEntitySummaryIsEmptyAndThreeEditedReferencesComeFromBundledArticles() throws {
        let unknown = ResourceGuide.Entry(id: "example:creature",name: "Unknown Creature",kinds: ["entity"],description: "",tags: [],properties: [:])
        XCTAssertTrue(unknown.summary.isEmpty)
        let archive = try TestResources.archive([
            ("assets/minecraft/lang/en_us.json",Data(#"{"entity.minecraft.enderman":"Enderman","entity.minecraft.piglin":"Piglin","entity.minecraft.ender_dragon":"Ender Dragon"}"#.utf8))])
        let guide = try ResourceGuide.load(archive)
        for id in ["minecraft:enderman","minecraft:piglin","minecraft:ender_dragon"] {
            let entry = try XCTUnwrap(guide.entry(id))
            XCTAssertFalse(entry.summary.isEmpty,id)
            XCTAssertTrue((2...4).contains(entry.facts.count),id)
            XCTAssertEqual(entry.source?.host,"www.minecraft.net")
            XCTAssertFalse(entry.facts.contains { $0.text.contains("placed in the world") },id)
        }
    }

    func testSavedEntityHealthKeepsPointsAndOnlyReadsAnActualMaximumAttribute() throws {
        func entity(_ attributes: [String:NBT] = [:]) throws -> WorldEntity {
            let fields: [String:NBT] = ["id":.string("minecraft:enderman"),"Health":.float(40),
                "Pos":.list(type: 6,[.double(0),.double(0),.double(0)])]
            return try XCTUnwrap(WorldEntity.read(.list(type: 10,[.compound(fields.merging(attributes) { _,new in new })])).first)
        }
        let original = try entity(),read = ResourceKnowledge.entity(original)
        XCTAssertEqual(read.health,40); XCTAssertNil(read.maximumHealth)
        XCTAssertEqual(read.facts.filter { $0.title == "Health" }.map(\.text),["40 HP"])
        for (key,value) in [
            ("Attributes",NBT.list(type: 10,[.compound(["Name":.string("minecraft:generic.max_health"),"Base":.double(60)])])),
            ("attributes",NBT.list(type: 10,[.compound(["id":.string("minecraft:max_health"),"base":.double(60)])]))] {
            let selected = try entity([key:value]),before = selected.data
            let facts = ResourceKnowledge.entity(selected)
            XCTAssertEqual(facts.maximumHealth,60)
            XCTAssertEqual(facts.facts.filter { $0.title == "Health" }.map(\.text),["40 HP"])
            XCTAssertEqual(selected.data,before)
        }
        let invalid = try entity(["Health":.float(-1)])
        XCTAssertNil(ResourceKnowledge.entity(invalid).health)
    }

    func testEmptyBlockCatalogStartsWithCommonMaterialsAndSearchKeepsExactNamespace() throws {
        let guide = try ResourceGuide.catalog.get()
        XCTAssertEqual(guide.search("",kind: "block",limit: 5).map(\.id),["minecraft:stone","minecraft:dirt","minecraft:grass_block","minecraft:cobblestone","minecraft:oak_planks"])
        XCTAssertEqual(guide.search("minecraft:oak_planks",kind: "block",limit: 1).first?.id,"minecraft:oak_planks")
        let custom = ResourceGuide.Entry(id: "example:stone",name: "A custom stone",kinds: ["block"],description: "",tags: [],properties: [:])
        let augmented = ResourceGuide(entries: guide.entries+[custom])
        XCTAssertEqual(augmented.search("example:stone",kind: "block",limit: 1).first?.id,custom.id)
        XCTAssertEqual(augmented.entry(custom.id)?.name,custom.name)
    }

    func testTextureAveragesKeepTransparentSamplesTintAndLibraryOwnershipExact() {
        let state = BlockState(name: "mod:plain",properties: [:])
        let texture = TexturePixels(name: "plain",rgba: [255,1,128,255,1,255,0,1,128,200,20,0])
        let materials = MaterialLibrary(textures: [texture],layers: ["mod:plain":0])
        for face in 0..<6 {
            XCTAssertEqual(materials.averageColor(for: state,face: face),SIMD4(128,128,64,255))
            XCTAssertEqual(materials.averageColor(for: state,face: face,tint: 0),SIMD4(0,0,0,255))
            let expected = SIMD4<UInt8>(UInt8(Int(128*pow(16.0/255,1/2.2))),
                UInt8(Int(128*pow(9.0/255,1/2.2))),UInt8(Int(64*pow(4.0/255,1/2.2))),255)
            XCTAssertEqual(materials.averageColor(for: state,face: face,tint: 0xff040910),expected)
        }
        let invisible = MaterialLibrary(textures: [TexturePixels(name: "plain",rgba: [255,255,255,0])],layers: ["mod:plain":0])
        XCTAssertEqual(invisible.averageColor(for: state),SIMD4(0,0,0,255))
        let replaced = MaterialLibrary(textures: [TexturePixels(name: "plain",rgba: [12,34,56,255])],layers: ["mod:plain":0])
        XCTAssertEqual(replaced.averageColor(for: state),SIMD4(12,34,56,255))
        XCTAssertEqual(materials.averageColor(for: state),SIMD4(128,128,64,255))
        XCTAssertEqual(MaterialLibrary(textures: [],layers: [:]).averageColor(for: state),SIMD4(255,0,255,255))
    }

    func testModNamesDoNotBorrowVanillaTexturesTintOrTransparency() {
        let names = ["grass_block_side","grass_block_top","dirt","water_still","oak_leaves","glass","oak_planks","short_grass"]
        let materials = MaterialLibrary(textures: [TexturePixels(name: "missing",rgba: [255,0,255,255])]+names.map {
            TexturePixels(name: $0,rgba: [255,255,255,255])
        },layers: Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element,UInt16($0.offset+1)) }))
        for name in ["grass_block","water","oak_leaves","glass","oak_stairs","short_grass"] {
            let mod = materials.material(BlockState(name: "mod:"+name,properties: [:]))
            XCTAssertEqual(mod.faces,Array(repeating: 0,count: 6),name)
            XCTAssertEqual(mod.tint,0xffffffff,name); XCTAssertEqual(mod.kind,.opaque,name)
        }
        let vanilla = materials.material(BlockState(name: "minecraft:grass_block",properties: [:]))
        XCTAssertEqual(vanilla.faces,[1,1,3,2,1,1])
        XCTAssertEqual(materials.material(BlockState(name: "minecraft:water",properties: [:])).kind,.translucent)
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
            ("assets/minecraft/models/item/unknown_test_item.json",Data("{}".utf8)),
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

    func testGuideDoesNotTurnObsoleteNamesOrTooltipTranslationKeysIntoItems() throws {
        let archive = try TestResources.archive([
            ("assets/minecraft/lang/en_us.json",Data(#"{"item.minecraft.clock":"Clock","item.minecraft.compass":"Compass","item.minecraft.scute":"Scute","item.modifiers.hand":"When in Hand","item.canUse.unknown":"Unknown"}"#.utf8)),
            ("assets/minecraft/models/item/clock.json",Data("{}".utf8)),
            ("assets/minecraft/items/compass.json",Data("{}".utf8))])
        let guide = try ResourceGuide.load(archive)
        XCTAssertTrue(guide.entry("clock")?.kinds.contains("item") == true)
        XCTAssertTrue(guide.entry("compass")?.kinds.contains("item") == true)
        for id in ["minecraft:scute","modifiers:hand","canUse:unknown"] { XCTAssertNil(guide.entry(id),id) }
    }

    func testEntityTranslationVariantsNeverBecomeCreatableCatalogEntries() throws {
        let archive = try TestResources.archive([
            ("assets/minecraft/lang/en_us.json",Data(#"{"entity.minecraft.falling_block":"Falling Block","entity.minecraft.falling_block_type":"Falling %s","entity.minecraft.rabbit":"Rabbit","entity.minecraft.killer_bunny":"The Killer Bunny","entity.example.falling_block_type":"Custom Falling Block"}"#.utf8))])
        let guide = try ResourceGuide.load(archive)
        for id in ["minecraft:falling_block_type","minecraft:killer_bunny"] { XCTAssertNil(guide.entry(id),id) }
        for id in ["minecraft:falling_block","minecraft:rabbit","example:falling_block_type"] {
            XCTAssertTrue(guide.entry(id)?.kinds.contains("entity") == true,id)
        }
    }
}
