import JigsawCore
import WorldModel
import XCTest

final class ConnectorOrientationTests: XCTestCase {
    func testEveryConnectorOrientationRotatesItsFrontAndTopTogether() {
        for orientation in JigsawConnector.orientations {
            let original = JigsawConnector(point: .zero, orientation: orientation)
            let rotated = original.rotatedY(1)
            XCTAssertEqual(rotated.front, SIMD3(-original.front.z, original.front.y, original.front.x))
            XCTAssertEqual(rotated.top, SIMD3(-original.top.z, original.top.y, original.top.x))
            XCTAssertEqual(original.rotatedY(4), original)
            XCTAssertEqual(original.rotatedY(-1).rotatedY(1), original)
        }
    }

    func testMatchingUsesOppositeFrontsAndTheAlignedTop() {
        for orientation in JigsawConnector.orientations {
            for other in JigsawConnector.orientations {
                for joint in ["aligned", "rollable"] {
                    let parent = JigsawConnector(point: .zero, orientation: orientation, name: "test:door", target: "test:door", joint: joint)
                    let child = JigsawConnector(point: .zero, orientation: other, name: "test:door", target: "test:door")
                    XCTAssertEqual(parent.matches(child), parent.front == -child.front && (joint == "rollable" || parent.top == child.top))
                }
            }
        }
    }
}
