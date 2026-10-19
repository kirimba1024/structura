import Voxel
import XCTest
import simd

final class EntityLookTests: XCTestCase {
    func testDirectionsRoundTripAndVerticalLookKeepsFacing() throws {
        for yaw in [-179.0,-90,0,42,179] { for pitch in [-89.0,-30,0,32,89] {
            let direction = EntityLook.direction(yaw: yaw,pitch: pitch)
            let angles = try XCTUnwrap(EntityLook.angles(from: .zero,to: direction,yaw: 0))
            XCTAssertEqual(angles.x,yaw,accuracy: 1e-9); XCTAssertEqual(angles.y,pitch,accuracy: 1e-9)
            XCTAssertEqual(simd_length(direction),1,accuracy: 1e-12)
        } }
        XCTAssertEqual(EntityLook.angles(from: .zero,to: SIMD3(0,2,0),yaw: 37),SIMD2(37,-90))
        XCTAssertNil(EntityLook.angles(from: .zero,to: .zero,yaw: 0))
        XCTAssertNil(EntityLook.angles(from: .zero,to: SIMD3(Double.nan,0,0),yaw: 0))
    }
}
