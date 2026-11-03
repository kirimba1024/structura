import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class SpiderPoseTests: XCTestCase {
    private struct Native: Decodable {
        let version: String
        let clientSHA256: String
        let poses: [String: [String: [Float]]]
    }

    func testEverySpiderLegMatchesTheNativeStandingPoseInBothFamilies() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeSpiderPose", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for kind in ["spider", "cave_spider"] {
            let layer = try XCTUnwrap(models.creatures[kind]?.layer)
            let root = try XCTUnwrap(models.parts[layer])
            let data = NBT.compound(["id": .string("minecraft:" + kind), "Foreign": .long(99)])
            for (name, values) in try XCTUnwrap(native.poses[kind]) where name.hasSuffix("_leg") {
                let actual = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: data))
                let expected = EntityPartTransform.local(values)
                for column in 0..<4 {
                    for row in 0..<4 {
                        XCTAssertEqual(actual[column][row], expected[column][row], accuracy: 0.000002, kind + "/" + name)
                    }
                }
            }
            let foreign = NBT.compound(["id": .string("mod:" + kind)])
            let leg = try XCTUnwrap(root.children["left_front_leg"])
            let unchanged = try XCTUnwrap(ArticulatedModel.anchor(root, name: "left_front_leg", data: foreign))
            XCTAssertEqual(unchanged, EntityPartTransform.local(leg.transform))
            XCTAssertEqual(data["Foreign"], .long(99))
        }
    }
}
