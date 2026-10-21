import Assets
import Meshing
import WorldModel
import XCTest
import simd

final class ArticulatedHeadTests: XCTestCase {
    func testSiblingHeadLayersFollowTheHeadButNestedLayersAreNotRotatedTwice() throws {
        let part = ModelPart(transform: [0,0,0,0,0,0,1,1,1],cubes: [],children: [:])
        let nested = ModelPart(transform: part.transform,cubes: [],children: ["hat":part])
        for children in [["head":part,"hat":part],["head":nested]] {
            let root = ModelPart(transform: part.transform,cubes: [],children: children)
            let data: NBT = .compound(["id":.string("minecraft:player"),"Rotation":.list(type: 5,[.float(71),.float(30)])])
            let head = try XCTUnwrap(ArticulatedModel.anchor(root,name: "head",data: data))
            let hat = try XCTUnwrap(ArticulatedModel.anchor(root,name: "hat",data: data))
            let expected = simd_float4x4(simd_quatf(angle: .pi/6,axis: SIMD3(1,0,0)))
            for axis in 0..<4 { for component in 0..<4 {
                XCTAssertEqual(head[axis][component],expected[axis][component],accuracy: 0.00001)
                XCTAssertEqual(hat[axis][component],expected[axis][component],accuracy: 0.00001)
            } }
        }
    }

    func testArmorStandHeadPoseAlsoMovesItsSiblingHelmetLayer() throws {
        let part = ModelPart(transform: [0,0,0,0,0,0,1,1,1],cubes: [],children: [:])
        let root = ModelPart(transform: part.transform,cubes: [],children: ["head":part,"hat":part])
        let data: NBT = .compound(["id":.string("minecraft:armor_stand"),"Pose":.compound(["Head":.list(type: 5,[.float(20),.float(35),.float(-10)])])])
        let head = try XCTUnwrap(ArticulatedModel.anchor(root,name: "head",data: data))
        let hat = try XCTUnwrap(ArticulatedModel.anchor(root,name: "hat",data: data))
        for axis in 0..<4 { XCTAssertEqual(head[axis],hat[axis]) }
        XCTAssertNotEqual(head.columns.1,matrix_identity_float4x4.columns.1)
    }
}
