import Assets
import Formats
import Foundation
import RenderStyle
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class RidingPoseTests: XCTestCase {
    private struct Capture: Decodable {
        struct Profile: Decodable {
            let kind: String
            let left: Bool
            let main: Bool
            let off: Bool
            let count: Int32
            let pitch: Float
            let vehicle: String
            let vehicleYaw: Float
            let yaw: Float
            let bodyYaw: Float
            let headYaw: Float
            var data: NBT {
                var fields: [String: NBT] = [
                    "id": .string("minecraft:" + kind), "LeftHanded": .byte(left ? 1 : 0), "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
                    "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
                    "Foreign": .long(9_007_199_254_740_993),
                ]
                let mainStack = NBT.compound(["id": .string("minecraft:iron_sword"), "count": .int(count)])
                let offStack = NBT.compound(["id": .string("minecraft:gold_ingot"), "count": .int(count)])
                if kind == "player" {
                    var items: [NBT] = []
                    if main, case .compound(var stack) = mainStack {
                        stack["Slot"] = .byte(0)
                        items.append(.compound(stack))
                    }
                    if off, case .compound(var stack) = offStack {
                        stack["Slot"] = .byte(-106)
                        items.append(.compound(stack))
                    }
                    fields["Inventory"] = .list(type: 10, items)
                    fields["SelectedItemSlot"] = .int(0)
                } else {
                    fields["HandItems"] = .list(type: 10, [main ? mainStack : .compound([:]), off ? offStack : .compound([:])])
                }
                return .compound(fields)
            }
        }
        struct Sample: Decodable {
            let profile: String
            let seconds: Double
            let walk: Bool
            let parts: [String: [Float]]
        }
        let version: String
        let clientSHA256: String
        let profiles: [String: Profile]
        let samples: [Sample]
        private enum CodingKeys: String, CodingKey {
            case version, profiles, samples
            case clientSHA256 = "client_sha256"
        }
    }

    func testPassengerIdleAndWalkMatchNativeModelsAndLivingVehicleYaw() throws {
        let capture = try JSONDecoder().decode(
            Capture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeRidingPose.json")))
        XCTAssertEqual(capture.version, "1.21.1")
        XCTAssertEqual(capture.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(capture.profiles.count, 84)
        XCTAssertEqual(capture.samples.count, 672)
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var maximumAngle = 0.0
        var maximumPosition: Float = 0
        var comparisons = 0
        for (name, profile) in capture.profiles {
            let samples = capture.samples.filter { $0.profile == name }
            for walk in [false, true] { XCTAssertEqual(Set(samples.filter { $0.walk == walk }.map(\.seconds)), [0, 0.25, 1, 5]) }
            let root = try XCTUnwrap(models.parts[try XCTUnwrap(models.creatures[profile.kind]).layer])
            let data = profile.data
            let encoded = try NBTWriter.encode(data)
            let entity = WorldEntity(
                id: "minecraft:" + profile.kind, position: .zero, yaw: profile.yaw, data: data,
                vehicle: .init(id: "minecraft:" + profile.vehicle, yaw: profile.vehicleYaw))
            let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
            XCTAssertEqual(appearance.bodyYaw, profile.bodyYaw, accuracy: 0.0001, name)
            XCTAssertEqual(appearance.headYaw, profile.headYaw, accuracy: 0.0001, name)
            XCTAssertEqual(EntityAnimationClips.available(entity, models: models).contains(.walk), !EntityModelParts.isIllager(data), name)
            if profile.kind == "piglin", profile.off, profile.count > 0 {
                XCTAssertEqual(EntityHeadPose.read(entity, models: models), .unavailable(.nativeAnimation))
            } else {
                XCTAssertNotNil(EntityHeadPose.read(entity, models: models).range, name)
            }
            for sample in samples {
                func actual(_ path: String) throws -> simd_float4x4 {
                    let key = path.split(separator: "/").last.map(String.init) ?? ""
                    let anchor = try XCTUnwrap(ArticulatedModel.anchor(root, name: key, data: data, riding: true, headYaw: appearance.headYaw))
                    let motion = ArticulatedModel.motion(root, name: key, data: data, riding: true, headYaw: appearance.headYaw)
                    if let motion { XCTAssertEqual(EntityMotion.sample(motion, at: sample.seconds, clip: .still), .identity) }
                    return (motion.map { EntityMotion.sample($0, at: sample.seconds, clip: sample.walk ? .walk : .idle).matrix } ?? matrix_identity_float4x4)
                        * anchor
                }
                for (path, values) in sample.parts {
                    var local = try actual(path)
                    if !path.isEmpty { local = try actual(path.split(separator: "/").dropLast().joined(separator: "/")).inverse * local }
                    let expected = EntityPartTransform.local(values)
                    let delta = rotation(local) * rotation(expected).inverse
                    let angle = 2 * atan2(simd_length(delta.imag), abs(delta.real))
                    XCTAssertLessThanOrEqual(angle, 0.001, "\(name)/\(path) at \(sample.seconds), walk \(sample.walk)")
                    maximumAngle = max(maximumAngle, angle)
                    for axis in 0..<3 {
                        let error = abs(local.columns.3[axis] - expected.columns.3[axis])
                        XCTAssertLessThanOrEqual(error, 0.003, "\(name)/\(path)")
                        maximumPosition = max(maximumPosition, error)
                    }
                    comparisons += 1
                }
            }
            XCTAssertEqual(try NBTWriter.encode(entity.data), encoded)
        }
        print(
            "STRUCTURA_RIDING_POSE=profiles=84,samples=672,comparisons=\(comparisons),maximum_angle_rad=\(maximumAngle),maximum_position=\(maximumPosition)")
    }

    func testWorldPreviewPickingAndDetachedCopyUseTheSameSavedPassengerPosition() throws {
        let materials = try TestResources.java1211Materials()
        let child = passenger()
        let values = try WorldEntity.read(.list(type: 10, [vehicle(child, yaw: 0)]))
        let rider = values[1]
        XCTAssertEqual(rider.position, .zero)
        XCTAssertEqual(rider.data, child)
        let key = try EntityTree.renderKey(rider)
        let detached = try XCTUnwrap(WorldEntity.read(.list(type: 10, [child])).first)
        XCTAssertNotEqual(key, try EntityTree.renderKey(detached))
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [rider])
        let source = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
        let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: source, column: column, animate: true)
        let mesh = try SurfaceMesh.build(entity: rider, materials: materials)
        XCTAssertEqual(packet.objects.count, mesh.faces.count)
        for (object, face) in zip(packet.objects, mesh.faces) {
            for (a, b) in zip(object.points, face.points) { XCTAssertLessThan(simd_length(SIMD3(a.x, a.y, a.z) - b), 0.00001) }
        }
        let preview = try EntityPreview.build(before: rider, after: rider, materials: materials)
        XCTAssertEqual(preview.geometry.replacedEntities, [key])
        let shape = try XCTUnwrap(EntityShape.build(rider, materials: materials))
        XCTAssertEqual(shape.faces, mesh.faces.map { Array($0.points) })
        XCTAssertEqual(preview.shape?.faces, shape.faces)
        let center = (shape.lower + shape.upper) / 2
        XCTAssertNotNil(shape.intersection(origin: center + SIMD3(0, 0, -5), direction: SIMD3(0, 0, 1)))
        let label = try XCTUnwrap(shape.labelAnchor)
        let shownLabel = try XCTUnwrap(preview.shape?.labelAnchor)
        XCTAssertEqual(label.position(at: 5, clip: .walk), shownLabel.position(at: 5, clip: .walk))
        let standing = try SurfaceMesh.build(entity: detached, materials: materials)
        XCTAssertNotEqual(mesh.faces.map { Array($0.points) }, standing.faces.map { Array($0.points) })
        let encoded = try NBTWriter.encode(child)
        XCTAssertEqual(try NBTWriter.encode(rider.data), encoded)
        XCTAssertEqual(try EntityTree.roots(values), [vehicle(child, yaw: 0)])
    }

    func testVehicleYawChangeInvalidatesPassengerKeysAndKeepsItsPoseInFlatEditPreview() throws {
        let materials = try TestResources.java1211Materials()
        let child = passenger()
        let before = vehicle(child, yaw: 0)
        let after = vehicle(child, yaw: 90)
        let old = try EntityTree.renderEntities([before])
        let new = try EntityTree.renderEntities([after])
        XCTAssertEqual(old[1].data, new[1].data)
        XCTAssertNotEqual(try EntityTree.renderKey(old[1]), try EntityTree.renderKey(new[1]))
        let difference = try EntityTree.renderDifference(from: old, to: new)
        XCTAssertEqual(difference.added.count, 2)
        XCTAssertEqual(difference.removed.count, 2)
        let duplicates = try EntityTree.renderDifference(from: [old[1], new[1], old[1]], to: [new[1], old[1]])
        XCTAssertTrue(duplicates.added.isEmpty)
        XCTAssertEqual(duplicates.removed, [old[1]])
        func clipboard(_ node: NBT) -> BlockClipboard {
            BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: [node])
        }
        let preview = try PreviewGeometry.build(before: clipboard(before), after: clipboard(after), origin: .zero, materials: materials)
        let added = preview.vertices.filter { UInt32($0.texture.w) & RenderPreviewModeMask != RenderPreviewRemoved }
        let expected = try SurfaceMesh.build(entity: XCTUnwrap(WorldEntity.read(.list(type: 10, [after])).first), materials: materials)
        let points = expected.faces.flatMap { face in [0, 1, 2, 0, 2, 3].map { face.points[$0] } }
        XCTAssertEqual(added.count, points.count)
        for (vertex, point) in zip(added, points) {
            XCTAssertLessThan(simd_length(SIMD3(vertex.position.x, vertex.position.y, vertex.position.z) - point), 0.00001)
        }
        XCTAssertEqual(preview.changedCells, 4)
        let unchanged = try PreviewGeometry.build(before: clipboard(after), after: clipboard(after), origin: .zero, materials: materials)
        XCTAssertTrue(unchanged.vertices.isEmpty)
        XCTAssertEqual(unchanged.changedCells, 0)
    }

    func testLivingVehicleYawBoundariesAndArmorStandPoseOverrides() throws {
        let materials = try TestResources.java1211Materials()
        for (yaw, vehicleYaw, expected) in [(50.0, 0.0, 0.0), (85, 0, 17), (120, 0, 52), (-120, 0, -52), (-170, 170, -190), (170, -170, 190)] {
            let entity = WorldEntity(
                id: "minecraft:skeleton", position: .zero, yaw: Float(yaw), data: passenger(), vehicle: .init(id: "minecraft:horse", yaw: Float(vehicleYaw)))
            XCTAssertEqual(RidingPose.bodyYaw(entity, livingVehicle: true), Float(expected), accuracy: 0.0001)
            XCTAssertEqual(RidingPose.bodyYaw(entity, livingVehicle: false), Float(yaw), accuracy: 0.0001)
        }
        let models = try XCTUnwrap(materials.objects)
        let carrying = NBT.compound(["id": .string("minecraft:enderman"), "carriedBlockState": .compound(["Name": .string("minecraft:stone")])])
        let seated = WorldEntity(id: "minecraft:enderman", position: .zero, yaw: 0, data: carrying, vehicle: .init(id: "minecraft:horse", yaw: 0))
        XCTAssertFalse(EntityAnimationClips.available(seated, models: models).contains(.walk))
        let standing = WorldEntity(id: seated.id, position: .zero, yaw: 0, data: carrying)
        XCTAssertTrue(EntityAnimationClips.available(standing, models: models).contains(.walk))
        let root = try XCTUnwrap(models.parts["ARMOR_STAND"])
        let pose = NBT.list(type: 5, [.float(20), .float(30), .float(40)])
        let data = NBT.compound(["id": .string("minecraft:armor_stand"), "Pose": .compound(["Head": pose, "RightLeg": pose, "LeftArm": pose])])
        for name in ["head", "body", "left_arm", "right_arm", "left_leg", "right_leg"] {
            XCTAssertEqual(
                ArticulatedModel.anchor(root, name: name, data: data), ArticulatedModel.anchor(root, name: name, data: data, riding: true, headYaw: 68))
        }
    }

    private func passenger() -> NBT {
        .compound([
            "id": .string("minecraft:skeleton"), "UUID": .ints([0, 0, 0, 2]), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            "Rotation": .list(type: 5, [.float(120), .float(30)]), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
    }

    private func vehicle(_ child: NBT, yaw: Float) -> NBT {
        .compound([
            "id": .string("minecraft:horse"), "UUID": .ints([0, 0, 0, 1]), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            "Rotation": .list(type: 5, [.float(yaw), .float(0)]), "Passengers": .list(type: 10, [child]),
        ])
    }

    private func rotation(_ matrix: simd_float4x4) -> simd_quatd {
        func axis(_ vector: SIMD4<Float>) -> SIMD3<Double> { simd_normalize(SIMD3(Double(vector.x), Double(vector.y), Double(vector.z))) }
        return simd_normalize(simd_quatd(simd_double3x3(axis(matrix.columns.0), axis(matrix.columns.1), axis(matrix.columns.2))))
    }
}
