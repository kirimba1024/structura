import Assets
import Meshing
import TestSupport
import WorldModel
import XCTest

final class PackAnimalModelTests: XCTestCase {
    func testSavedChestFlagControlsAdultAndBabyGeometryInTheWorldAndPreview() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for kind in ["llama", "trader_llama", "donkey", "mule"] {
            for age in [0, -24000] {
                for chest in [nil, Int8(0), Int8(1)] {
                    var fields: [String: NBT] = [
                        "id": .string("minecraft:" + kind), "Age": .int(Int32(age)),
                        "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Foreign": .long(9_007_199_254_740_993),
                    ]
                    if let chest { fields["ChestedHorse"] = .byte(chest) }
                    let node = NBT.compound(fields)
                    let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
                    let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
                    let layer = appearance.layer + (appearance.exactBaby ? "_BABY" : "")
                    let root = try XCTUnwrap(models.parts[layer], layer)
                    let context = "\(kind), Age=\(age), ChestedHorse=\(String(describing: chest))"
                    let chests = ArticulatedModel.faces(root, data: node, only: ["left_chest", "right_chest"])
                    let visible = chest == 1 && (!kind.contains("llama") || age == 0)
                    XCTAssertEqual(chests.count, visible ? 12 : 0, context)
                    let expected = ArticulatedModel.faces(root, data: node).count
                    XCTAssertGreaterThan(expected, 24, context)
                    let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
                    let empty = TerrainPacket(
                        address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
                    for animated in [false, true] {
                        let packet = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column, animate: animated)
                        XCTAssertEqual(packet.objects.count, expected, context + ", animated=\(animated)")
                        XCTAssertTrue(packet.objects.allSatisfy(\.valid), context)
                        XCTAssertTrue(packet.issues.isEmpty, context)
                    }
                    XCTAssertEqual(try SurfaceMesh.build(entity: entity, materials: materials).faces.count, expected, context)
                    XCTAssertEqual(entity.data, node, context)
                }
            }
        }
    }
}
