import XCTest
@testable import Assets

final class CreativeResourceGroupTests: XCTestCase {
    func testItemsAndCreaturesHaveUsefulTabsBesideTheBlockGroups() {
        let cases: [(String,Set<CreativeResourceGroup>)] = [
            ("iron_pickaxe",[.tools]),("iron_sword",[.combat]),("diamond_helmet",[.combat]),
            ("apple",[.food]),("milk_bucket",[.food,.tools]),("splash_potion",[.food]),
            ("diamond",[.ingredients]),("oak_chest_boat",[.tools,.redstone]),("pig_spawn_egg",[.spawnEggs])
        ]
        for (id,expected) in cases {
            let entry = ResourceGuide.Entry(id: "minecraft:"+id,name: id,kinds: ["item"],description: "",tags: [],properties: [:])
            XCTAssertEqual(CreativeResourceGroup.groups(entry),expected,id)
        }
        let cow = ResourceGuide.Entry(id: "minecraft:cow",name: "Cow",kinds: ["entity"],description: "",tags: [],properties: [:])
        XCTAssertEqual(CreativeResourceGroup.groups(cow),[.creatures])
    }

    func testUnknownNamespacesKeepTheirOwnIdentityOutsideVanillaGroups() {
        for kind in ["block","item","entity"] {
            let entry = ResourceGuide.Entry(id: "example:iron_sword",name: "Custom resource",kinds: [kind],description: "",tags: [],properties: [:])
            XCTAssertEqual(CreativeResourceGroup.groups(entry),kind == "entity" ? [.otherEntities] : [.other])
        }
    }
}
