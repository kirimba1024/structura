import Assets
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

final class EntityEffectTests: XCTestCase {
    func testEffectMetadataIsBoundedAndDoesNotChangeSavedEntityData() throws {
        let data: NBT = .compound(["id":.string("minecraft:area_effect_cloud"),"Pos":.list(type: 6,[.double(1.25),.double(64),.double(-9.5)]),
            "Radius":.float(500),"Color":.int(0x22bb55),"Foreign":.long(9_007_199_254_740_993)])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,[data])).first)
        let effect = try XCTUnwrap(EntityEffect.read(entity))
        XCTAssertTrue(effect.valid); XCTAssertEqual(effect.radius,16)
        XCTAssertEqual(effect.position,entity.position)
        XCTAssertEqual(effect.color.y,Float(0xbb)/255,accuracy: 0.001)
        XCTAssertEqual(entity.data,data)
        XCTAssertEqual(try JSONDecoder().decode(EntityEffect.self,from: JSONEncoder().encode(effect)),effect)
        XCTAssertEqual(effect.translated(SIMD3(4,5,6)).position,entity.position+SIMD3(4,5,6))
        XCTAssertNotNil(EntityBounds.box(entity))
        XCTAssertFalse(EntityEffect.supports("minecraft:marker"))
        XCTAssertFalse(EntityEffect.supports("mod:lightning_bolt"))
    }
}
