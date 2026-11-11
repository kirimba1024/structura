import Voxel
import XCTest
import simd

final class EntityLookTests: XCTestCase {
    func testDirectionsRoundTripAndVerticalLookKeepsFacing() throws {
        for yaw in [-179.0, -90, 0, 42, 179] {
            for pitch in [-89.0, -30, 0, 32, 89] {
                let direction = EntityLook.direction(yaw: yaw, pitch: pitch)
                let angles = try XCTUnwrap(EntityLook.angles(from: .zero, to: direction, yaw: 0))
                XCTAssertEqual(angles.x, yaw, accuracy: 1e-9)
                XCTAssertEqual(angles.y, pitch, accuracy: 1e-9)
                XCTAssertEqual(simd_length(direction), 1, accuracy: 1e-12)
            }
        }
        XCTAssertEqual(EntityLook.angles(from: .zero, to: SIMD3(0, 2, 0), yaw: 37), SIMD2(37, -90))
        XCTAssertNil(EntityLook.angles(from: .zero, to: .zero, yaw: 0))
        XCTAssertNil(EntityLook.angles(from: .zero, to: SIMD3(Double.nan, 0, 0), yaw: 0))
    }

    func testAimUsesTheHeadPivotAfterTurningTheBody() throws {
        for yaw in [-179.0, -45, 0, 100, 179] {
            for targetYaw in [-150.0, -20, 45, 170] {
                for pitch in [-65.0, 0, 45] {
                    let body = SIMD3<Double>(12, 70, -18)
                    let angle = yaw * Double.pi / 180
                    let local = SIMD3<Double>(0.15, 1.4, 0.65)
                    let head = body + SIMD3(cos(angle) * local.x - sin(angle) * local.z, local.y, sin(angle) * local.x + cos(angle) * local.z)
                    let turn = targetYaw * Double.pi / 180
                    let expectedHead = body + SIMD3(cos(turn) * local.x - sin(turn) * local.z, local.y, sin(turn) * local.x + cos(turn) * local.z)
                    let target = expectedHead + EntityLook.direction(yaw: targetYaw, pitch: pitch) * 3
                    let actual = try XCTUnwrap(EntityLook.aim(from: body, head: head, to: target, yaw: yaw))
                    XCTAssertEqual(actual.x, targetYaw, accuracy: 1e-8)
                    XCTAssertEqual(actual.y, pitch, accuracy: 1e-8)
                }
            }
        }
        XCTAssertNil(EntityLook.aim(from: .zero, head: SIMD3(0, 1, 0.6), to: SIMD3(0, 1, 0.2), yaw: 0))
        XCTAssertNil(EntityLook.aim(from: .zero, head: SIMD3(0.2, 1, 0.6), to: SIMD3(0, 2, 0), yaw: 0))
        XCTAssertEqual(EntityLook.aim(from: .zero, head: SIMD3(0, 1, 0), to: SIMD3(0, 3, 0), yaw: 37), SIMD2(37, -90))
    }
}
