import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class NativeEntityLocomotionTests: XCTestCase {
    private struct Capture: Decodable {
        struct Sample: Decodable {
            let kind: String
            let clip: String
            let seconds: Double
            let matrices: [String: [Float]]
        }
        struct Reaction: Decodable {
            let clip: String
            let ticks: Int
            let matrix: [Float]
        }
        let samples: [Sample]
        let reactions: [Reaction]
    }
    private func capture() throws -> Capture {
        try JSONDecoder().decode(
            Capture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeEntityLocomotion.json")))
    }
    private func matrix(_ values: [Float]) -> simd_float4x4 {
        simd_float4x4(
            SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
            SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15]))
    }
    func testNativeProceduralIdleAndLocomotionUseTheSameGlobalBoneTransforms() throws {
        let native = try capture()
        XCTAssertEqual(native.samples.count, 176)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var compared = 0
        var mismatches: [String] = []
        for sample in native.samples {
            guard sample.clip == "idle" || EntityWalkMotion.supports(sample.kind) || sample.kind == "turtle" else { continue }
            let data = NBT.compound(["id": .string("minecraft:" + sample.kind)])
            let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures[sample.kind]).layer])
            for (name, values) in sample.matrices {
                guard EntityModelParts.visible(name, data: data) else { continue }
                let key = name == "root" && root.children["root"] == nil ? "" : name
                let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: key, data: data))
                let motion = ArticulatedModel.motion(root, name: key, data: data)
                let actual =
                    (motion.map { EntityMotion.sample($0, at: sample.seconds, clip: .init(rawValue: sample.clip), clipTime: sample.seconds).matrix }
                        ?? matrix_identity_float4x4) * anchor
                var expected = matrix(values)
                expected.columns.3 *= SIMD4(16, 16, 16, 1)
                var difference: Float = 0
                for point: SIMD4<Float> in [.init(0, 0, 0, 1), .init(2, 8, -3, 1)] {
                    let a = actual * point
                    let b = expected * point
                    for axis in 0..<3 {
                        difference = max(difference, abs(a[axis] - b[axis]))
                    }
                }
                if difference > 0.008 { mismatches.append("\(sample.kind)/\(sample.clip)/\(name) at \(sample.seconds): \(difference)") }
                compared += 1
            }
        }
        XCTAssertGreaterThan(compared, 1000)
        XCTAssertEqual(Array(mismatches.prefix(100)), [], "\(mismatches.count) mismatched bones")
    }
    func testHurtNeverTiltsAndDeathMatchesNativeRendererIncludingNamedPoseOverride() throws {
        let native = try capture()
        XCTAssertEqual(native.reactions.count, 12)
        let joint = EntityPartMotion.Joint(parent: matrix_identity_float4x4, rest: [0, 0, 0, 0, 0, 0, 1, 1, 1], channels: [])
        let motion = EntityPartMotion(joints: [joint], deathAngle: .pi / 2)
        let upsideDown = EntityPartTransform.local([0, 36, 0, 0, 0, .pi, 1, 1, 1])
        let named = motion.placed(upsideDown, root: .init(basis: matrix_identity_float4x4, neutral: matrix_identity_float4x4))
        var pivot = matrix_identity_float4x4
        pivot.columns.3.y = 24.016
        for sample in native.reactions {
            let time = Double(sample.ticks) / 20
            let expected = pivot * matrix(sample.matrix) * pivot.inverse
            let actual = EntityMotion.sample(motion, at: time, clip: .init(rawValue: sample.clip), clipTime: time).matrix
            for point: SIMD4<Float> in [.init(0, 0, 0, 1), .init(2, 18, -3, 1)] {
                for axis in 0..<3 {
                    XCTAssertEqual((actual * point)[axis], (expected * point)[axis], accuracy: 0.0001, "\(sample.clip)/\(sample.ticks)")
                }
            }
            if sample.clip == "death", sample.ticks > 0 {
                let normal = EntityMotion.sample(named, at: time, clip: .death, clipTime: time).matrix * upsideDown
                for column in 0..<4 { for row in 0..<4 { XCTAssertEqual(normal[column][row], expected[column][row], accuracy: 0.0001) } }
            }
        }
    }
    func testHiddenAnimationGeometryStaysOutsideStaticFacesAndHurtKeepsSavedPose() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for kind in ["frog", "armadillo"] {
            let data = NBT.compound(["id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])])
            let entity = WorldEntity(id: "minecraft:" + kind, position: .zero, yaw: 0, data: data)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            XCTAssertFalse(mesh.animationFaces.isEmpty, kind)
            XCTAssertTrue(mesh.faces.allSatisfy { $0.motion?.visibleAtRest != false }, kind)
            XCTAssertTrue(mesh.animationFaces.allSatisfy { $0.motion?.visibleAtRest == false }, kind)
            for face in mesh.animationFaces {
                let motion = try XCTUnwrap(face.motion)
                let hidden = EntityMotion.sample(motion, at: 0, clip: .still)
                XCTAssertEqual(hidden.point(.zero), hidden.point(SIMD3(1, 2, 3)), kind)
            }
            XCTAssertTrue(EntityAnimationClips.available(entity, models: models).contains(.death))
        }
        let data = NBT.compound(["id": .string("minecraft:camel"), "IsSitting": .byte(1), "Rotation": .list(type: 5, [.float(0), .float(20)])])
        let root = try XCTUnwrap(models.parts["CAMEL"])
        for face in ArticulatedModel.geometry(root, data: data, animate: true, animations: models.animations["camel"] ?? [:]) {
            let motion = try XCTUnwrap(face.motion)
            XCTAssertEqual(EntityMotion.sample(motion, at: 0.25, clip: .hurt), .identity)
        }
    }
}
