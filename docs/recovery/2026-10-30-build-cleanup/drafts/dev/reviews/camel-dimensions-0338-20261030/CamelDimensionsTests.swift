import Assets
import Formats
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd
@testable import Meshing

final class CamelDimensionsTests: XCTestCase {
    private struct Profile: Decodable { let size: [Float]; let age_scale: Float; let names: [String: Bool] }
    private struct Pose: Decodable { let matrix: [Float]; let mesh: [[[Float]]] }
    private struct Native: Decodable { let version: String; let client_sha256: String; let profiles: [String: Profile]; let poses: [String: Pose] }

    func testBabyAndSittingBoundsMatchTheNativeBodyInsteadOfGenericHalfScale() throws {
        let native = try reference()
        for sitting in [false,true] { for baby in [false,true] {
            let profile = try XCTUnwrap(native.profiles["\(sitting)-\(baby)"]),saved = try entity(sitting: sitting,baby: baby)
            let box = try XCTUnwrap(EntityBounds.box(saved))
            XCTAssertEqual(box.upper.x-box.lower.x,Double(profile.size[0]),accuracy: 0.000001)
            XCTAssertEqual(box.upper.y-box.lower.y,Double(profile.size[1]),accuracy: 0.000001)
            XCTAssertEqual(box.lower.y,saved.position.y)
        } }
    }

    func testTwelveNativeRendererMatricesAndFullMeshesMatchBothInvertedNames() throws {
        let native = try reference(),materials = try TestResources.java1211Materials()
        XCTAssertEqual(native.version,"1.21.1");XCTAssertEqual(native.profiles.count,4);XCTAssertEqual(native.poses.count,12)
        XCTAssertEqual(native.client_sha256,"499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        for sitting in [false,true] { for baby in [false,true] { for yaw: Float in [0,90,237] { for name in ["Dinnerbone","Grumm"] {
            let key = "\(sitting)-\(baby)-\(Int(yaw))",pose = try XCTUnwrap(native.poses[key]),saved = try entity(sitting: sitting,baby: baby,yaw: yaw,name: name)
            XCTAssertTrue(NamedEntityPose.active(saved.data))
            let appearance = try XCTUnwrap(EntityAppearance(saved,models: try XCTUnwrap(materials.objects))),coordinates = appearance.placement(yaw: yaw)
            let changed = try XCTUnwrap(NamedEntityPose.transform(saved,baseline: coordinates.baseline,scale: coordinates.scale)),expected = try matrix(pose.matrix)
            for vertex: SIMD3<Float> in [SIMD3(-4,0,2),SIMD3(2,12,-7),SIMD3(3,24,4)] {
                let p = changed*SIMD4(vertex,1),actual = coordinates.point(SIMD3(p.x,p.y,p.z)),reference = expected*SIMD4(vertex,1)
                for axis in 0..<3 { XCTAssertEqual(actual[axis],SIMD3(-reference.x,reference.y,-reference.z)[axis],accuracy: 0.00002,key) }
            }
            let mesh = try SurfaceMesh.build(entity: saved,materials: materials)
            let actual = ordered(mesh.faces.flatMap { Array($0.points) })
            let reference = ordered(pose.mesh.flatMap { $0 }.map { SIMD3(-$0[0]+0.5,$0[1],-$0[2]+0.5) })
            XCTAssertEqual(actual.count,reference.count,key)
            for (a,b) in zip(actual,reference) { for axis in 0..<3 { XCTAssertEqual(a[axis],b[axis],accuracy: 0.0001,key) } }
            XCTAssertTrue(mesh.limitations.isEmpty)
        } } } }
    }

    func testNativeNameDecisionAndOrdinaryHeightKeepTheExistingExclusions() throws {
        let native = try reference()
        for sitting in [false,true] { for baby in [false,true] {
            let profile = try XCTUnwrap(native.profiles["\(sitting)-\(baby)"])
            for (name,inverted) in profile.names { XCTAssertEqual(NamedEntityPose.active(try entity(sitting: sitting,baby: baby,name: name).data),inverted) }
        } }
        for extra: [String: NBT] in [["DeathTime":.short(1)],["SleepingX":.int(0),"SleepingY":.int(0),"SleepingZ":.int(0)]] {
            let saved = try entity(sitting: true,baby: true,name: "Dinnerbone",extra: extra)
            XCTAssertFalse(NamedEntityPose.active(saved.data))
        }
        let foreign = try entity(sitting: true,baby: true,name: "Dinnerbone",id: "other:camel")
        XCTAssertFalse(NamedEntityPose.active(foreign.data))
        let unknown = try XCTUnwrap(EntityBounds.box(foreign))
        let plainForeign = try XCTUnwrap(EntityBounds.box(try entity(baby: true,id: "other:camel")))
        XCTAssertEqual(unknown.upper.y-unknown.lower.y,plainForeign.upper.y-plainForeign.lower.y)
    }

    func testWorldPreviewAndExactRayKeepTheSameTypedSavedEntity() throws {
        let materials = try TestResources.java1211Materials()
        for sitting in [false,true] { for baby in [false,true] {
            let saved = try entity(sitting: sitting,baby: baby,yaw: 23,name: "Grumm"),plain = try entity(sitting: sitting,baby: baby,yaw: 23)
            let before = try SNBT.encode(saved.data),mesh = try SurfaceMesh.build(entity: saved,materials: materials)
            let shape = try XCTUnwrap(EntityShape.build(saved,materials: materials)),preview = try EntityPreview.build(before: plain,after: saved,materials: materials)
            XCTAssertEqual(shape.faces,mesh.faces.map { Array($0.points) });XCTAssertEqual(preview.shape?.faces,shape.faces)
            XCTAssertNotEqual(shape.faces,try EntityShape.build(plain,materials: materials)?.faces)
            let face = try XCTUnwrap(shape.faces.first),point = face.reduce(SIMD3<Float>.zero,+)/4,normal = simd_normalize(simd_cross(face[1]-face[0],face[2]-face[0]))
            XCTAssertNotNil(shape.intersection(origin: SIMD3<Double>(Double(point.x+normal.x),Double(point.y+normal.y),Double(point.z+normal.z)),direction: SIMD3<Double>(-Double(normal.x),-Double(normal.y),-Double(normal.z))))
            XCTAssertEqual(try SNBT.encode(saved.data),before);XCTAssertEqual(saved.data["UUID"],.ints([1,2,3,4]))
            XCTAssertEqual(saved.data["Foreign"],.compound(["Exact":.long(9_007_199_254_740_993),"Empty":.list(type: 4,[])]))
        } }
    }

    private func reference() throws -> Native {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeCamelDimensions",withExtension: "json",subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Native.self,from: Data(contentsOf: url))
    }
    private func entity(sitting: Bool = false,baby: Bool = false,yaw: Float = 0,name: String = "Normal",id: String = "minecraft:camel",extra: [String: NBT] = [:]) throws -> WorldEntity {
        var data: [String: NBT] = ["id":.string(id),"Age":.int(baby ? -24000 : 0),"LastPoseTick":.long(sitting ? -1234 : 1234),"UUID":.ints([1,2,3,4]),
            "Pos":.list(type: 6,[.double(0.5),.double(0),.double(0.5)]),"Rotation":.list(type: 5,[.float(yaw),.float(0)]),"CustomName":.string("\"\(name)\""),
            "Foreign":.compound(["Exact":.long(9_007_199_254_740_993),"Empty":.list(type: 4,[])])]
        data.merge(extra) { _,new in new }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10,[.compound(data)])).first)
    }
    private func matrix(_ values: [Float]) throws -> simd_float4x4 {
        XCTAssertEqual(values.count,16)
        return simd_float4x4(columns: (SIMD4(values[0],values[1],values[2],values[3]),SIMD4(values[4],values[5],values[6],values[7]),SIMD4(values[8],values[9],values[10],values[11]),SIMD4(values[12],values[13],values[14],values[15])))
    }
    private func ordered(_ values: [SIMD3<Float>]) -> [SIMD3<Float>] {
        values.sorted { a,b in for axis in 0..<3 where abs(a[axis]-b[axis])>0.00001 { return a[axis]<b[axis] };return false }
    }
}
