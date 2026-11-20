import Assets
import Formats
import Foundation
import RenderStyle
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Meshing

final class NamedSpecialRootTests: XCTestCase {
    private struct Capture: Decodable {
        struct Sample: Decodable {
            let profile: String
            let yaw: Float
            let death: Int16
            let root: [Float]
            let heads: [String: [Float]]
        }
        struct Numeric: Decodable {
            let type: String
            let value: String
            let integer: Int32
            let ticks: Int16
        }
        let version: String
        let clientSHA256: String
        let profiles: [String: NativeNamedRootProfile]
        let samples: [Sample]
        let numericInputs: [Numeric]
        private enum CodingKeys: String, CodingKey {
            case version, profiles, samples
            case clientSHA256 = "client_sha256"
            case numericInputs = "numeric_inputs"
        }
    }

    func testNamesDimensionsAndSavedHeadLocalsMatchFiveNativeRendererFamilies() throws {
        let capture = try capture()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(capture.profiles.count, 384)
        XCTAssertEqual(capture.samples.count, 1536)
        XCTAssertEqual(Set(capture.profiles.values.map(\.kind)), ["pufferfish", "slime", "magma_cube", "phantom", "wither"])
        let reflection = simd_float4x4(diagonal: SIMD4<Float>(-1, 1, -1, 1))
        var maximumRoot: Float = 0
        var maximumHead: Float = 0
        var heads = 0
        for sample in capture.samples {
            let profile = try XCTUnwrap(capture.profiles[sample.profile])
            let entity = try profile.entity(yaw: sample.yaw, death: sample.death)
            let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
            XCTAssertEqual(appearance.layer.lowercased(), profile.modelKey)
            let actual = appearance.placement(yaw: appearance.bodyYaw).matrix(appearance.modelTransform(entity))
            let expected = reflection * (try matrix(sample.root))
            maximumRoot = max(maximumRoot, error(actual, expected))
            XCTAssertLessThan(error(actual, expected), 0.00005, "\(sample.profile):\(profile.kind),yaw=\(sample.yaw),death=\(sample.death)")
            let bounds = try XCTUnwrap(EntityBounds.box(entity))
            XCTAssertEqual(Float(bounds.upper.x - bounds.lower.x), profile.width, accuracy: 0.00001, sample.profile)
            XCTAssertEqual(Float(bounds.upper.y - bounds.lower.y), profile.height, accuracy: 0.00001, sample.profile)
            XCTAssertEqual(try XCTUnwrap(EntityBounds.standingEyeHeight(entity)), profile.eye, accuracy: 0.00001, sample.profile)
            let root = try XCTUnwrap(models.parts[appearance.layer])
            for (path, values) in sample.heads {
                let names = path.split(separator: "/").map(String.init)
                let head = try XCTUnwrap(names.last)
                let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: head, data: entity.data, riding: appearance.riding, headYaw: appearance.headYaw))
                let parent =
                    try names.dropLast().last.map {
                        try XCTUnwrap(ArticulatedModel.anchor(root, name: $0, data: entity.data, riding: appearance.riding, headYaw: appearance.headYaw))
                    } ?? matrix_identity_float4x4
                let local = parent.inverse * anchor
                XCTAssertEqual(values.count, 9)
                let difference = error(local, EntityPartTransform.local(values))
                maximumHead = max(maximumHead, difference)
                XCTAssertLessThan(difference, 0.00002, "\(sample.profile):\(path),yaw=\(sample.yaw),death=\(sample.death)")
                heads += 1
            }
        }
        XCTAssertEqual(heads, 1152)
        print("STRUCTURA_NAMED_SPECIAL_ROOTS=profiles=384,roots=1536,head_locals=\(heads),maximum_root_error=\(maximumRoot),maximum_head_error=\(maximumHead)")
    }

    func testNativeIntegerAndShortReadsPreserveTypedInputsAndExactIntegerAccess() throws {
        let samples = try capture().numericInputs
        XCTAssertEqual(samples.count, 19)
        for sample in samples {
            let value = try NativeNamedRootProfile.tag(type: sample.type, value: sample.value)
            let original = try NBTWriter.encode(.compound(["Value": value]))
            XCTAssertEqual(value.javaInt ?? 0, sample.integer, "\(sample.type):\(sample.value)")
            XCTAssertEqual(value.javaShort ?? 0, sample.ticks, "\(sample.type):\(sample.value)")
            XCTAssertEqual(try NBTWriter.encode(.compound(["Value": value])), original)
        }
        XCTAssertNil(NBT.double(1.75).integer)
        XCTAssertEqual(NBT.long(9_007_199_254_740_993).integer, 9_007_199_254_740_993)
        for value in [NBT.string("12"), .compound([:]), .list(type: 4, [])] {
            XCTAssertNil(value.javaInt)
            XCTAssertNil(value.javaShort)
        }
    }

    func testWorldPreviewPickingLabelsAndIssuesShareNamedSizedModelsWithoutChangingNBT() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let profiles = try capture().profiles.values.filter(\.gallery)
        XCTAssertEqual(profiles.count, 22)
        for profile in profiles {
            for death in [Int16(0), 4] {
                let entity = try profile.entity(death: death)
                let bytes = try NBTWriter.encode(entity.data)
                let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
                let empty = TerrainPacket(
                    address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
                let packet = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column, cells: [], animate: true)
                let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
                let visible = packet.objects.filter { $0.motionIndex == 0 || packet.motions[Int($0.motionIndex) - 1].visibleAtRest }
                XCTAssertFalse(mesh.faces.isEmpty)
                XCTAssertEqual(visible.count, mesh.faces.count)
                for (object, face) in zip(visible, mesh.faces) {
                    for (a, b) in zip(object.points, face.points) { XCTAssertLessThan(simd_length(SIMD3(a.x, a.y, a.z) - b), 0.00001) }
                }
                let preview = try EntityPreview.build(before: entity, after: entity, materials: materials)
                let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
                XCTAssertEqual(shape.faces, mesh.faces.map { Array($0.points) })
                XCTAssertEqual(preview.shape?.faces, shape.faces)
                XCTAssertEqual(shape.labelPosition(at: 0), preview.shape?.labelPosition(at: 0))
                let face = try XCTUnwrap(shape.faces.first)
                let center = face.reduce(SIMD3<Float>.zero, +) / Float(face.count)
                let normal = simd_normalize(simd_cross(face[1] - face[0], face[2] - face[0]))
                XCTAssertNotNil(shape.intersection(origin: SIMD3<Double>(center + normal * 4), direction: SIMD3<Double>(-normal)))
                if profile.kind == "wither" {
                    let issue = "Wither side-head rotations are not saved; initial angles are shown."
                    XCTAssertTrue(packet.issues.contains(issue))
                    XCTAssertTrue(mesh.limitations.contains(issue))
                    XCTAssertEqual(EntityHeadPose.read(entity, models: models), .unavailable(.multipleHeads))
                }
                if profile.kind == "phantom" { XCTAssertEqual(EntityHeadPose.read(entity, models: models), .unavailable(.bodyPitch)) }
                XCTAssertEqual(try NBTWriter.encode(entity.data), bytes)
                XCTAssertEqual(entity.data["UUID"], .ints([1, 2, 3, 4]))
                XCTAssertEqual(entity.data["Empty"], .list(type: 4, []))
            }
        }
    }

    func testStillWitherAppliesNativeSideHeadsAtZeroPitchWithoutANameOrVehicle() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let profile = try XCTUnwrap(capture().profiles.values.first { $0.kind == "wither" && !$0.named && !$0.rider && $0.value == "0" })
        var fields = try profile.fields()
        fields["Rotation"] = .list(type: 5, [.float(137), .float(0)])
        let entity = WorldEntity(id: "minecraft:wither", position: .zero, yaw: 137, data: .compound(fields))
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
        let animated = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column, cells: [], animate: true)
        let still = try SurfaceMesh.build(entity: entity, materials: materials)
        XCTAssertFalse(still.faces.isEmpty)
        XCTAssertEqual(animated.objects.count, still.faces.count)
        for (object, face) in zip(animated.objects, still.faces) {
            for (a, b) in zip(object.points, face.points) { XCTAssertLessThan(simd_length(SIMD3(a.x, a.y, a.z) - b), 0.00001) }
        }
    }

    private func error(_ first: simd_float4x4, _ second: simd_float4x4) -> Float {
        var result: Float = 0
        for column in 0..<4 { for row in 0..<4 { result = max(result, abs(first[column][row] - second[column][row])) } }
        return result
    }

    private func matrix(_ values: [Float]) throws -> simd_float4x4 {
        XCTAssertEqual(values.count, 16)
        return simd_float4x4(
            SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
            SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15]))
    }

    private func capture() throws -> Capture {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeNamedSpecialRoots", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Capture.self, from: Data(contentsOf: url))
    }
}
