import WorldModel
import XCTest

final class EntityPoseTests: XCTestCase {
    func testGridSnapCentersTheContainingBlockAndKeepsFeetHeightAndAngles() throws {
        for (input, expected) in [
            (SIMD3(2.1, 4.5, 7.9), SIMD3(2.5, 4.5, 7.5)), (SIMD3(-0.1, -3.25, -16.9), SIMD3(-0.5, -3.25, -16.5)), (SIMD3(-16, 2, 0), SIMD3(-15.5, 2, 0.5)),
        ] {
            let data: NBT = .compound([
                "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(input.x), .double(input.y), .double(input.z)]),
                "Rotation": .list(type: 5, [.float(30), .float(-15)]),
            ])
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
            let result = EntityPose(entity).snappingPosition()
            XCTAssertEqual(result.position, expected)
            XCTAssertEqual(result.yaw, 30)
            XCTAssertEqual(result.pitch, -15)
            XCTAssertEqual(result.snappingPosition(), result)
            let pose = EntityPose(entity)
            XCTAssertEqual(pose.snappingPosition(along: .x).position, SIMD3(expected.x, input.y, input.z))
            XCTAssertEqual(pose.snappingPosition(along: .y), pose)
            XCTAssertEqual(pose.snappingPosition(along: .z).position, SIMD3(input.x, input.y, expected.z))
            XCTAssertEqual(entity.data, data)
        }
    }
}
