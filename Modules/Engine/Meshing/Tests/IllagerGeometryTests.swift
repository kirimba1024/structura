import Assets
import Formats
import Meshing
import TestSupport
import WorldModel
import XCTest

final class IllagerGeometryTests: XCTestCase {
    func testIdleAndEquippedIllagersHaveOneSetOfArmsAndBothHeldItems() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let items = EntityItems(library: models, materials: materials)
        for kind in ["evoker", "vindicator", "pillager", "illusioner"] {
            let root = try XCTUnwrap(models.parts[kind.uppercased()])
            for equipped in [false, true] {
                let flower: NBT = .compound(["id": .string("minecraft:allium"), "count": .int(1)])
                var fields: [String: NBT] = [
                    "id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]), "Foreign": .long(7),
                ]
                if equipped { fields["HandItems"] = .list(type: 10, [flower, flower]) }
                let data = NBT.compound(fields)
                let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
                let parts: Set<String> =
                    equipped ? ["head", "body", "left_arm", "right_arm", "left_leg", "right_leg"] : ["head", "body", "arms", "left_leg", "right_leg"]
                let expectedBody = ArticulatedModel.faces(root, data: data, only: parts).count
                let held = equipped ? try XCTUnwrap(items.stack(flower)).count * 2 : 0
                let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
                XCTAssertEqual(mesh.faces.count, expectedBody + held, kind)
                XCTAssertEqual(entity.data, data)
            }
        }
    }

    func testUnsupportedArmorHasAnExplicitPreviewIssueAndKeepsTheSavedEquipment() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let helmet: NBT = .compound(["id": .string("minecraft:iron_helmet"), "count": .int(1), "Foreign": .long(9)])
        let data: NBT = .compound([
            "id": .string("minecraft:evoker"), "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]),
            "ArmorItems": .list(type: 10, [.compound([:]), .compound([:]), .compound([:]), helmet]),
        ])
        let entities = try WorldEntity.read(.list(type: 10, [data]))
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
        let packet = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column)
        XCTAssertTrue(packet.issues.contains { $0.contains("iron_helmet") && $0.contains("Saved equipment is kept") })
        XCTAssertEqual(column.entities.first?.data, data)
    }
}
