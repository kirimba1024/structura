import Assets
import Formats
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Meshing

final class RendererRootTests: XCTestCase {
    func testSquidsAndPhantomsMatchTheirNativeRendererRoots() throws {
        let roots = try reference()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        var checked = 0
        var mismatched: [String] = []
        for (id, values) in roots.sorted(by: { $0.key < $1.key }) {
            for (key, value) in values.sorted(by: { $0.key < $1.key }) where key != "renderer" {
                let yaw = try XCTUnwrap(key.components(separatedBy: "yaw-").last.flatMap(Float.init))
                let kind = String(id.dropFirst(10))
                var extra: [String: NBT] = [:]
                var pitch: Float = 0
                if kind == "phantom" {
                    extra["Size"] = .int(try XCTUnwrap(Int32(key.components(separatedBy: "-")[1])))
                    pitch = try XCTUnwrap(Float(key.components(separatedBy: "-pitch-")[1].components(separatedBy: "-yaw-")[0]))
                }
                let saved = try entity(kind, yaw: yaw, pitch: pitch, extra: extra)
                let appearance = try XCTUnwrap(EntityAppearance(saved, models: models), key)
                let coordinates = appearance.placement(yaw: yaw)
                let transform = appearance.modelTransform(saved) ?? matrix_identity_float4x4
                let expected = try matrix(XCTUnwrap(value as? [Double]).map(Float.init))
                for vertex: SIMD3<Float> in [SIMD3(-4, 0, 2), SIMD3(2, 12, -7), SIMD3(3, 24, 4)] {
                    let changed = transform * SIMD4(vertex, 1)
                    let actual = coordinates.point(SIMD3(changed.x, changed.y, changed.z))
                    let point = expected * SIMD4(vertex, 1)
                    let native = SIMD3(point.x, point.y, point.z)
                    if (0..<3).contains(where: { abs(actual[$0] - native[$0]) > 0.00005 }) { mismatched.append("\(id) \(key)") }
                }
                checked += 1
            }
        }
        XCTAssertEqual(Array(Set(mismatched)).sorted(), [])
        XCTAssertEqual(checked, 36)
    }

    func testWorldPreviewPickingAndExportShareTheRootsAndKeepSavedData() throws {
        let materials = try TestResources.java1211Materials()
        for (kind, pitch, extra) in [("squid", Float(0), [:]), ("glow_squid", 0, [:]), ("phantom", 45, ["Size": NBT.int(5)])]
            as [(String, Float, [String: NBT])]
        {
            let saved = try entity(kind, yaw: 37, pitch: pitch, extra: extra)
            let before = saved.data
            let world = try packet(saved, materials: materials)
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            let shape = try XCTUnwrap(EntityShape.build(saved, materials: materials), kind)
            let preview = try EntityPreview.build(before: saved, after: saved, materials: materials)
            let worldPoints = world.objects.map { $0.points.map { SIMD3($0.x, $0.y, $0.z) } }
            let surfacePoints = mesh.faces.map { Array($0.points) }
            XCTAssertFalse(worldPoints.isEmpty, kind)
            XCTAssertEqual(faces(worldPoints), faces(surfacePoints), kind)
            XCTAssertEqual(shape.faces, surfacePoints, kind)
            XCTAssertEqual(faces(try XCTUnwrap(preview.shape).faces), faces(shape.faces), kind)
            let export = try SurfaceMesh.build(
                BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [0], objects: [], entities: [saved.data]),
                materials: materials)
            XCTAssertEqual(faces(export.faces.map { Array($0.points) }), faces(worldPoints), kind)
            XCTAssertEqual(saved.data, before, kind)
            XCTAssertEqual(saved.data["UUID"], .ints([1, 2, 3, 4]), kind)
            XCTAssertEqual(saved.data["Foreign"]?["Empty"], .list(type: 4, []), kind)
        }
    }

    func testLevelOrInvalidPhantomPitchKeepsTheLevelBody() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let level = try entity("phantom", yaw: 20, pitch: 0, extra: ["Size": .int(2)])
        let offset = try XCTUnwrap(EntityAppearance(level, models: models)?.modelTransform(level))
        for pitch in [Float.nan, .infinity] {
            let saved = try entity("phantom", yaw: 20, pitch: pitch, extra: ["Size": .int(2)])
            XCTAssertEqual(try XCTUnwrap(EntityAppearance(saved, models: models)?.modelTransform(saved)), offset)
        }
        let diving = try entity("phantom", yaw: 20, pitch: 30, extra: ["Size": .int(2)])
        XCTAssertNotEqual(try XCTUnwrap(EntityAppearance(diving, models: models)?.modelTransform(diving)), offset)
    }

    private func faces(_ values: [[SIMD3<Float>]]) -> [[SIMD3<Float>]: Int] {
        Dictionary(grouping: values.map { $0.map { ($0 * 4096).rounded(.toNearestOrAwayFromZero) } }, by: { $0 }).mapValues { $0.count }
    }

    private func reference() throws -> [String: [String: Any]] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeRendererRoots", withExtension: "json", subdirectory: "Fixtures"))
        let native = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(native["version"] as? String, "1.21.1")
        XCTAssertEqual(native["client_sha256"] as? String, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual((native["failures"] as? [String: Any])?.count, 0)
        return try XCTUnwrap(native["roots"] as? [String: [String: Any]])
    }

    private func matrix(_ values: [Float]) throws -> simd_float4x4 {
        XCTAssertEqual(values.count, 16)
        return simd_float4x4(
            columns: (
                SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
                SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15])
            ))
    }

    private func packet(_ saved: WorldEntity, materials: MaterialLibrary) throws -> TerrainPacket {
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [saved])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        return try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column)
    }

    private func entity(_ kind: String, yaw: Float, pitch: Float, extra: [String: NBT] = [:]) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
            "Foreign": .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ]
        fields.merge(extra) { _, last in last }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
