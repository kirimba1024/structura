import Assets
import Meshing
import RenderStyle
import TestSupport
import Voxel
import WorldModel
import XCTest

final class FluidSolidityTests: XCTestCase {
    private let oracle = Result { try NativeFluidOracle.load() }
    private var walls: [(BlockState, Bool)] {
        [
            (.init(name: "minecraft:glass", properties: [:]), true),
            (.init(name: "minecraft:ice", properties: [:]), true),
            (.init(name: "minecraft:stone", properties: [:]), true),
            (.init(name: "minecraft:oak_slab", properties: ["type": "bottom", "waterlogged": "false"]), true),
            (.init(name: "minecraft:snow", properties: ["layers": "1"]), false),
            (.init(name: "minecraft:snow", properties: ["layers": "8"]), false),
            (.init(name: "minecraft:chest", properties: ["facing": "north", "type": "single", "waterlogged": "false"]), true),
        ]
    }

    func testNativeFluidSolidityIsIndependentOfTransparencyCoverageAndModelGeometry() throws {
        let materials = try TestResources.java1211Materials()
        for kind in ["water", "lava"] {
            for level in [0, 5, 8] {
                for (wall, solid) in walls {
                    try verify(kind: kind, level: level, wall: wall, solid: solid, point: .init(x: 8, y: 8, z: 8), materials: materials)
                }
            }
        }
        let chest = try XCTUnwrap(walls.last?.0)
        XCTAssertTrue(RenderBlock(state: chest, materials: materials).isAir)
        XCTAssertTrue(RenderBlock(state: chest, materials: materials).fluidSolid == true)
    }

    func testNativeFluidCornersRemainCorrectAcrossPositiveNegativeAndSectionSeams() throws {
        let materials = try TestResources.java1211Materials()
        for point in [BlockPosition(x: 15, y: 15, z: 15), .init(x: -1, y: -1, z: -1), .init(x: 511, y: 31, z: 511)] {
            for (kind, level, wall) in [("water", 0, walls[0]), ("lava", 5, walls[1]), ("water", 8, walls[3]), ("lava", 0, walls[5])] {
                try verify(kind: kind, level: level, wall: wall.0, solid: wall.1, point: point, materials: materials)
            }
        }
    }

    func testAFluidAboveStillMakesTheLowerCornersReachFullHeight() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 15, y: 15, z: 15)
        let state = BlockState(name: "minecraft:water", properties: ["level": "0"])
        var states = chamber(point: point, fluid: state, wall: walls[0].0)
        states[point + SIMD3(0, 1, 0)] = state
        let columns = MeshColumnsFixture.columns(states, around: point)
        let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials, merge: false)
        let faces = fluidFaces(packet, at: point)
        XCTAssertFalse(faces.isEmpty)
        XCTAssertFalse(faces.contains { $0.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask == 3 })
        let expected = try oracle.get().row(kind: "water", level: 0, wall: walls[0].0, above: true).packed
        XCTAssertEqual(expected, [127, 127, 127, 127])
        for quad in faces { for corner in 0..<4 { XCTAssertEqual(quad.shape >> (corner * 7) & 127, expected[corner]) } }
    }

    func testAnUnverifiedProfileKeepsTheModelAndExplicitlyReportsApproximateFluidHeight() throws {
        let native = try TestResources.java1211Materials()
        let materials = MaterialLibrary(textures: native.textures, layers: native.layers, models: native.models, objects: native.objects)
        let point = BlockPosition(x: 8, y: 8, z: 8)
        let fluid = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let columns = MeshColumnsFixture.columns(chamber(point: point, fluid: fluid, wall: walls[0].0), around: point)
        let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials, merge: false)
        XCTAssertTrue(packet.issues.contains(TerrainPacket.unverifiedFluidSolidityIssue))
        XCTAssertFalse(fluidFaces(packet, at: point).isEmpty)
        XCTAssertTrue(columns[point.column]?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) == fluid)
    }

    func testRepairedPreviewUsesTheFinalFluidShapeBesideNewSolidWalls() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: -1, y: 15, z: -1)
        let fluid = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let states = chamber(point: point, fluid: fluid, wall: walls[0].0)
        let columns = MeshColumnsFixture.columns(states, around: point)
        let changed = states.keys.filter { $0 != point }
        let preview = try PreviewBlocks.build(changed: changed, columns: columns, origin: point, materials: materials, check: {})
        let layer = Float(materials.material(fluid).faces[3])
        let top = preview.vertices.indices.filter { preview.vertices[$0].texture.z == layer && preview.position(at: $0).y > Double(point.y) }
        XCTAssertGreaterThanOrEqual(top.count, 6)
        for index in top { XCTAssertEqual(preview.position(at: index).y - Double(point.y), Double(Float(113) / 127), accuracy: 0.000001) }
        let bounds = BlockSelection(point + SIMD3(-1, -1, -1), point + SIMD3(1, 1, 1))
        let clipboard = try ClipboardCapture.read(bounds, columns: columns)
        let result = try IsolationMesher.prepare(
            in: bounds, entity: nil, changes: Set(columns.keys), columns: columns, previous: columns, materials: materials, faceLimit: 10000)
        let isolatedPacket = try XCTUnwrap(result.packets.first { $0.address == point.column })
        let isolatedFluid = fluidFaces(isolatedPacket, at: point)
        XCTAssertFalse(isolatedFluid.isEmpty)
        for quad in isolatedFluid { for corner in 0..<4 { XCTAssertEqual(quad.shape >> (corner * 7) & 127, 113) } }
        let isolated = try SurfaceMesh.build(clipboard, materials: materials)
        let surfaces = isolated.faces.filter { $0.texture == Int(layer) }
        let maximum = try XCTUnwrap(surfaces.flatMap(\.points).map(\.y).max())
        XCTAssertEqual(maximum, 1 + Float(113) / 127, accuracy: 0.000001)
    }

    private func verify(kind: String, level: Int, wall: BlockState, solid: Bool, point: BlockPosition, materials: MaterialLibrary) throws {
        let fluid = BlockState(name: "minecraft:" + kind, properties: ["level": String(level)])
        let columns = MeshColumnsFixture.columns(chamber(point: point, fluid: fluid, wall: wall), around: point)
        let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials, merge: false)
        let faces = fluidFaces(packet, at: point)
        let native = try oracle.get().row(kind: kind, level: level, wall: wall)
        XCTAssertEqual(native.solid, solid)
        let expected = try XCTUnwrap(native.packed.first)
        XCTAssertTrue(native.packed.allSatisfy { $0 == expected })
        XCTAssertEqual(expected, solid ? (level == 5 ? 42 : 113) : (level == 5 ? 14 : 94))
        let context = "\(kind) level=\(level) wall=\(wall) point=\(point)"
        XCTAssertFalse(faces.isEmpty, context)
        XCTAssertFalse(packet.issues.contains(TerrainPacket.unverifiedFluidSolidityIssue), context)
        for quad in faces {
            for corner in 0..<4 { XCTAssertEqual(quad.shape >> (corner * 7) & 127, expected, context) }
            let mesh = try SurfaceMesh.unpack(
                quad, offset: SIMD3(Float(point.column.x * 16), 0, Float(point.column.z * 16)), models: materials.models?.quads ?? [])
            XCTAssertLessThanOrEqual(try XCTUnwrap(mesh.points.map(\.y).max()), Float(point.y) + Float(expected) / 127 + 0.000001, context)
        }
        if wall.name == "minecraft:glass" || wall.name == "minecraft:ice" {
            XCTAssertEqual(
                Set(faces.map { $0.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask }),
                Set((0..<6).map(UInt32.init)), context)
        }
    }

    private func chamber(point: BlockPosition, fluid: BlockState, wall: BlockState) -> [BlockPosition: BlockState] {
        var states = [point: fluid]
        for offset in [SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)] { states[point + offset] = wall }
        return states
    }

    private func fluidFaces(_ packet: TerrainPacket, at point: BlockPosition) -> [TerrainQuad] {
        (packet.opaque + packet.translucent).filter {
            $0.shape & UInt32(RenderFluidShape) != 0 && Int(RenderPositionX($0.position)) == point.x & 15
                && Int(RenderPositionY($0.position)) == point.y && Int(RenderPositionZ($0.position)) == point.z & 15
        }
    }
}
