import Assets
import Formats
import Meshing
import TestSupport
import WorldModel
import XCTest
import simd

final class HeldItemGeometryTests: XCTestCase {
    func testFoxMouthItemsFollowTheHeadForAdultsAndCubsWithoutChangingEquipment() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for item in ["minecraft:emerald", "minecraft:feather"] {
            for age in [0, -100] {
                let stack: NBT = .compound(["id": .string(item), "count": .int(1), "Foreign": .long(17)])
                var centers: [SIMD3<Float>] = []
                for pitch in [-30, 30] {
                    var fields: [String: NBT] = [
                        "id": .string("minecraft:fox"), "Age": .int(Int32(age)), "Foreign": .long(29),
                        "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]), "Rotation": .list(type: 5, [.float(0), .float(Float(pitch))]),
                    ]
                    let bare = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
                    let body = try SurfaceMesh.build(entity: bare, materials: materials).faces.count
                    fields["HandItems"] = .list(type: 10, [stack, .compound([:])])
                    let data = NBT.compound(fields)
                    let entities = try WorldEntity.read(.list(type: 10, [data]))
                    let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
                    let empty = TerrainPacket(
                        address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
                    let packet = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column)
                    let held = try XCTUnwrap(EntityItems(library: models, materials: materials).stack(stack))
                    XCTAssertEqual(packet.objects.count, body + held.count)
                    XCTAssertFalse(packet.issues.contains { $0.contains("Held item") })
                    XCTAssertEqual(column.entities.first?.data, data)
                    let points = packet.objects.dropFirst(body).flatMap(\.points).map { SIMD3($0.x, $0.y, $0.z) }
                    if !points.isEmpty {
                        XCTAssertTrue(points.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
                        centers.append(points.reduce(.zero, +) / Float(points.count))
                    }
                }
                if centers.count == 2 { XCTAssertGreaterThan(simd_distance(centers[0], centers[1]), 0.1, "The mouth item follows head tilt") }
            }
        }
    }
}
