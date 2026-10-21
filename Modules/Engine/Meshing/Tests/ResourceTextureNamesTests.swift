import Assets
import Meshing
import TestSupport
import WorldModel
import XCTest

final class ResourceTextureNamesTests: XCTestCase {
    func testTexturesComeFromTheSelectedBlockEntityAndDroppedItem() throws {
        let materials = try TestResources.java1211Materials()
        let bed = ResourceTextureNames.block(BlockState(name: "minecraft:blue_bed",properties: [:]),materials: materials)
        XCTAssertTrue(bed.contains("entity/bed/blue"))
        let cow = WorldEntity(id: "minecraft:cow",position: .zero,yaw: 0,data: .compound([:]))
        XCTAssertEqual(ResourceTextureNames.entity(cow,materials: materials),["entity/cow/cow"])
        let item = WorldEntity(id: "minecraft:item",position: .zero,yaw: 0,data: .compound(["Item":.compound(["id":.string("minecraft:allium")])]))
        let names = ResourceTextureNames.entity(item,materials: materials)
        XCTAssertFalse(names.isEmpty)
        XCTAssertEqual(names,ResourceTextureNames.item("minecraft:allium",materials: materials))
        for textures in [bed,names,ResourceTextureNames.entity(cow,materials: materials)] {
            XCTAssertEqual(try ResourceTexture.load(textures,archives: materials.sourceArchives).count,textures.count)
        }
        XCTAssertTrue(ResourceTextureNames.block(BlockState(name: "foreign:stone",properties: [:]),materials: materials).isEmpty)
    }
}
