import Assets
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class EquippedPoseTests: XCTestCase {
    func testZeroCountHandsHaveNoItemGeometryOrPoseAndMalformedCountsStayVisibleInIssues() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        func packet(_ data: NBT) throws -> TerrainPacket {
            let entity = WorldEntity(id: try XCTUnwrap(data["id"]?.text), position: .zero, yaw: 0, data: data)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let source = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            return try ObjectMesher(library: models, materials: materials).attach(to: source, column: column)
        }
        for kind in ["piglin", "pillager"] {
            let baseline = try packet(.compound(["id": .string("minecraft:" + kind)]))
            for count: NBT in [.byte(0), .short(0), .int(0), .long(0), .string("unknown")] {
                let stack = NBT.compound(["id": .string("minecraft:gold_ingot"), "count": count])
                let data = NBT.compound([
                    "id": .string("minecraft:" + kind), "HandItems": .list(type: 10, [.compound([:]), stack]), "Foreign": .long(42),
                ])
                let encoded = try NBTWriter.encode(data)
                let result = try packet(data)
                if count.integer == 0 {
                    XCTAssertFalse(HumanoidPose.admiring(data))
                    XCTAssertEqual(result.objects.count, baseline.objects.count)
                    var remaining = baseline.objects.flatMap(\.points)
                    for point in result.objects.flatMap(\.points) {
                        guard let index = remaining.firstIndex(where: { simd_distance($0, point) < 0.000001 }) else {
                            XCTFail("A zero-count stack changed the creature geometry: \(kind)")
                            break
                        }
                        remaining.remove(at: index)
                    }
                    XCTAssertTrue(remaining.isEmpty, kind)
                    XCTAssertTrue(result.issues.isEmpty)
                } else {
                    XCTAssertTrue(result.issues.contains { $0.contains("Hand item count is invalid") })
                }
                XCTAssertEqual(try NBTWriter.encode(data), encoded)
            }
        }
    }

}
