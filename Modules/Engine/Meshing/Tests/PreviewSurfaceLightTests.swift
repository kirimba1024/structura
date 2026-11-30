import Assets
import Meshing
import RenderStyle
import TestSupport
import Voxel
import WorldModel
import XCTest

final class PreviewSurfaceLightTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let log = BlockState(name: "minecraft:birch_log", properties: ["axis": "y"])
    private let normals = [SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]
    private let darkCorners = [2, 3, 2, 1, 3, 2]
    private let points: [[SIMD3<Float>]] = [
        [SIMD3(0, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 1), SIMD3(0, 1, 0)],
        [SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(1, 1, 1)],
        [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 0, 1), SIMD3(0, 0, 1)],
        [SIMD3(0, 1, 1), SIMD3(1, 1, 1), SIMD3(1, 1, 0), SIMD3(0, 1, 0)],
        [SIMD3(1, 0, 0), SIMD3(0, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0)],
        [SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(0, 1, 1)],
    ]

    func testFinalSolidSampleClassificationAgreesAcrossAllPhysicalCornersAndBothLightChannels() throws {
        let materials = try TestResources.java1211Materials()
        for point in [BlockPosition(x: 8, y: 8, z: 8), .init(x: 15, y: 15, z: 15), .init(x: -1, y: -1, z: -1)] {
            for face in 0..<6 {
                let diagonal = diagonal(point, face: face)
                for channel in [UInt8(0xf0), 0x0f] {
                    let before = MeshColumnsFixture.columns([point: stone], around: point) { $0 == diagonal ? (channel == 0xf0 ? 0x30 : 0x03) : channel }
                    let after = MeshColumnsFixture.replacingBlocks([point: stone, diagonal: log], in: before)
                    for erasing in [false, true] {
                        let final = erasing ? before : after
                        let packet = TerrainMesher.build(
                            try XCTUnwrap(before[point.column]), neighbors: before, materials: materials, cells: [point], merge: false, surfaceContext: final)
                        let quad = try faceQuad(packet, point: point, face: face)
                        let expected = (0..<4).map { corner -> UInt32 in
                            guard erasing, corner == darkCorners[face] else { return UInt32(channel) }
                            return channel == 0xf0 ? 0xc0 : 0x0c
                        }
                        let ambient: [UInt32] = (0..<4).map { !erasing && $0 == darkCorners[face] ? 1 : 0 }
                        try verify(quad, point: point, face: face, expected: expected, ambient: ambient, materials: materials)
                        let world = TerrainMesher.build(
                            try XCTUnwrap(final[point.column]), neighbors: final, materials: materials, cells: [point], merge: false)
                        XCTAssertEqual(quad.savedLight, try faceQuad(world, point: point, face: face).savedLight)
                        let preview = try PreviewBlocks.build(changed: [diagonal], columns: final, origin: point, materials: materials, check: {})
                        let vertices = try previewFace(preview, face: face)
                        for vertex in vertices {
                            XCTAssertEqual(RenderPreviewHasLight(UInt32(vertex.position.w)), 1)
                            let p = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)
                            let corner = try XCTUnwrap(points[face].firstIndex(of: p))
                            XCTAssertEqual(RenderPreviewLightSample(UInt32(vertex.texture.w)), expected[corner])
                        }
                        for address in before.keys { XCTAssertEqual(before[address]?.light, final[address]?.light) }
                    }
                }
            }
        }
    }

    func testGlassSolidityDoesNotReplaceTheIndependentLightOcclusionRule() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: -1, y: 15, z: -1)
        let diagonal = diagonal(point, face: 3)
        let before = MeshColumnsFixture.columns([point: stone], around: point) { $0 == diagonal ? 0x30 : 0xf0 }
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let after = MeshColumnsFixture.replacingBlocks([point: stone, diagonal: glass], in: before)
        let packet = TerrainMesher.build(
            try XCTUnwrap(before[point.column]), neighbors: before, materials: materials, cells: [point], merge: false, surfaceContext: after)
        let quad = try faceQuad(packet, point: point, face: 3)
        try verify(quad, point: point, face: 3, expected: [0xf0, 0xc0, 0xf0, 0xf0], ambient: [0, 0, 0, 0], materials: materials)
        XCTAssertEqual(quad.surface >> RenderAmbientShift & 255, 0)
    }

    func testKnownZeroAndUnavailableLightRemainDistinctInRepairedPreview() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 15, y: 15, z: 15)
        let diagonal = diagonal(point, face: 3)
        let before = MeshColumnsFixture.columns([point: stone], around: point) { _ in 0 }
        let after = MeshColumnsFixture.replacingBlocks([point: stone, diagonal: log], in: before)
        let known = TerrainMesher.build(
            try XCTUnwrap(before[point.column]), neighbors: before, materials: materials, cells: [point], merge: false, surfaceContext: after)
        XCTAssertEqual(try faceQuad(known, point: point, face: 3).savedLight, 0)
        var unknown = after
        for address in Array(unknown.keys) { unknown[address]?.light = nil }
        let absent = TerrainMesher.build(
            try XCTUnwrap(unknown[point.column]), neighbors: unknown, materials: materials, cells: [point], merge: false, surfaceContext: unknown)
        XCTAssertNil(try faceQuad(absent, point: point, face: 3).savedLight)
        let a = try PreviewBlocks.build(changed: [diagonal], columns: after, origin: point, materials: materials, check: {})
        let b = try PreviewBlocks.build(changed: [diagonal], columns: unknown, origin: point, materials: materials, check: {})
        let knownFace = try previewFace(a, face: 3)
        let unknownFace = try previewFace(b, face: 3)
        for vertex in knownFace {
            XCTAssertEqual(RenderPreviewHasLight(UInt32(vertex.position.w)), 1)
            XCTAssertEqual(RenderPreviewLightSample(UInt32(vertex.texture.w)), 0)
        }
        for vertex in unknownFace { XCTAssertEqual(RenderPreviewHasLight(UInt32(vertex.position.w)), 0) }
    }

    private func diagonal(_ point: BlockPosition, face: Int) -> BlockPosition {
        var offset = normals[face]
        for axis in 0..<3 where axis != face / 2 { offset[axis] += 1 }
        return point + offset
    }

    private func faceQuad(_ packet: TerrainPacket, point: BlockPosition, face: Int) throws -> TerrainQuad {
        try XCTUnwrap(
            packet.opaque.first {
                Int(RenderPositionX($0.position)) == point.x & 15 && Int(RenderPositionY($0.position)) == point.y
                    && Int(RenderPositionZ($0.position)) == point.z & 15 && $0.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask == UInt32(face)
                    && $0.surface & RenderTerrainBackFace == 0
            })
    }

    private func verify(_ quad: TerrainQuad, point: BlockPosition, face: Int, expected: [UInt32], ambient: [UInt32], materials: MaterialLibrary) throws {
        let light = try XCTUnwrap(quad.savedLight)
        let mesh = try SurfaceMesh.unpack(quad, offset: SIMD3(Float(point.column.x * 16), 0, Float(point.column.z * 16)), models: materials.models?.quads ?? [])
        for vertex in 0..<4 {
            let corner = Int(RenderTerrainCorner(quad.surface, UInt32(vertex)))
            let local = mesh.points[vertex] - SIMD3<Float>(point.vector)
            let physical = try XCTUnwrap(points[face].firstIndex(of: local))
            XCTAssertEqual(RenderCornerLight(light, UInt32(corner)), expected[physical])
            XCTAssertEqual(quad.surface >> UInt32(Int(RenderAmbientShift) + corner * 2) & 3, ambient[physical])
        }
    }

    private func previewFace(_ geometry: PreviewGeometry, face: Int) throws -> [PreviewVertex] {
        let expected = Set(points[face])
        var matching: [[PreviewVertex]] = []
        for start in stride(from: 0, to: geometry.vertices.count, by: 6) {
            let vertices = (start..<start + 6).map { index in
                let vertex = geometry.vertices[index]
                let point = SIMD3<Float>(geometry.position(at: index) - geometry.origin.vector)
                return PreviewVertex(position: SIMD4(point, vertex.position.w), texture: vertex.texture, color: vertex.color)
            }
            guard vertices.allSatisfy({ RenderPreviewMode(UInt32($0.texture.w)) == UInt32(RenderPreviewCommitted) }) else { continue }
            let actual = Set(vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) })
            if actual == expected { matching.append(vertices) }
        }
        XCTAssertEqual(matching.count, 1)
        return try XCTUnwrap(matching.first)
    }
}
