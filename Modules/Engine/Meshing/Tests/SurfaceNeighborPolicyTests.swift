import Assets
import Formats
import Foundation
import Meshing
import RenderStyle
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

final class SurfaceNeighborPolicyTests: XCTestCase {
    func testNativeFamiliesKeepOnlyTheirRequiredBoundariesInAndAcrossChunks() throws {
        let materials = try TestResources.java1211Materials()
        let cases: [(String, String, Int, Int)] = [
            ("glass", "glass", 10, 0), ("oak_leaves", "oak_leaves", 12, 0),
            ("slime_block", "slime_block", 0, 22), ("honey_block", "honey_block", 0, 22),
            ("frosted_ice", "frosted_ice", 0, 10), ("red_stained_glass", "blue_stained_glass", 0, 12),
            ("glass", "stone", 11, 0), ("stone", "stone", 10, 0),
        ]
        for (a, b, opaque, blend) in cases {
            for origin in [7, 15] {
                let packets = try pair(state(a), state(b), materials: materials, origin: .init(x: origin, y: 8, z: 8))
                XCTAssertEqual(packets.reduce(0) { $0 + $1.opaque.count }, opaque, "\(a) / \(b) / \(origin)")
                XCTAssertEqual(packets.reduce(0) { $0 + $1.translucent.count }, blend, "\(a) / \(b) / \(origin)")
            }
        }
        let ages = try pair(state("frosted_ice", ["age": "0"]), state("frosted_ice", ["age": "3"]), materials: materials, origin: .init(x: 15, y: 8, z: 8))
        XCTAssertEqual(ages.reduce(0) { $0 + $1.translucent.count }, 10)
    }

    func testRootsAndPaneConnectionsUseDirectionsRatherThanAlphaMode() throws {
        let materials = try TestResources.java1211Materials()
        let roots = try state("mangrove_roots")
        for axis in [0, 1, 2] {
            let packets = try pair(roots, roots, materials: materials, axis: axis)
            XCTAssertEqual(packets.reduce(0) { $0 + $1.opaque.count }, axis == 1 ? 30 : 32)
        }
        let a = try state("glass_pane", ["east": "true"])
        let b = try state("glass_pane", ["west": "true"])
        let connected = try pair(a, b, materials: materials, origin: .zero)
        let shared = try connected.flatMap { packet in
            try packet.opaque.map { try SurfaceMesh.unpack($0, offset: .zero, models: materials.models!.quads) }
        }.filter { $0.points.allSatisfy { abs($0.x - 1) < 0.00001 } }
        XCTAssertTrue(shared.isEmpty)
        let open = try pair(a, state("glass_pane"), materials: materials, origin: .zero)
        let exposed = try open.flatMap { packet in
            try packet.opaque.map { try SurfaceMesh.unpack($0, offset: .zero, models: materials.models!.quads) }
        }.filter { $0.points.allSatisfy { abs($0.x - 1) < 0.00001 } }
        XCTAssertFalse(exposed.isEmpty)
    }

    func testNativePackingCarriesTheActualLayerWithoutGrowingTerrainQuads() throws {
        let materials = try TestResources.java1211Materials()
        for (name, surface) in [
            ("stone", BlockSurface.opaque), ("glass", .cutout), ("glass_pane", .cutoutMipped),
            ("oak_leaves", .cutoutMipped), ("slime_block", .translucent), ("frosted_ice", .translucent),
        ] {
            let value = try state(name)
            let block = RenderBlock(state: value, materials: materials)
            XCTAssertEqual(block.surface, surface, name)
            let packets = try pair(value, .air, materials: materials)
            let quads = packets.flatMap { $0.opaque + $0.translucent }
            XCTAssertFalse(quads.isEmpty, name)
            XCTAssertTrue(quads.allSatisfy { ($0.surface >> RenderTerrainKindShift) & 7 == surface.rawValue }, name)
        }
        XCTAssertEqual(MemoryLayout<TerrainQuad>.stride, 20)
    }

    func testPngAlphaCannotOverrideNativeSolidOrCutoutButDeclaredBlendCan() throws {
        let rules = try XCTUnwrap(BlockRenderRules.load(version: "1.21.1"))
        let rgba: [UInt8] = Array(repeating: [100, 40, 180, 127], count: 256).flatMap { $0 }
        for forced in [false, true] {
            let source =
                "{\"textures\":{\"all\":{\"sprite\":\"minecraft:block/probe\",\"force_translucent\":\(forced)}},\"elements\":[{\"from\":[0,0,0],\"to\":[16,16,16],\"faces\":{\"up\":{\"texture\":\"#all\",\"cullface\":\"up\"}}}]}"
            for (name, expected) in [("stone", BlockSurface.opaque), ("glass", .cutout), ("frogspawn", .cutout)] {
                let path = "assets/minecraft/blockstates/\(name).json"
                let files = [
                    path: Data("{\"variants\":{\"\":{\"model\":\"minecraft:block/probe\"}}}".utf8),
                    "assets/minecraft/models/block/probe.json": Data(source.utf8),
                ]
                let loader = BlockModelLoader(layers: ["probe": 1], opaque: [], translucent: [1]) { files[$0] }
                let models = try loader.load(states: [path])
                let materials = MaterialLibrary(
                    textures: [.init(name: "missing", rgba: rgba), .init(name: "probe", rgba: rgba)], layers: ["probe": 1], models: models, surfaceRules: rules)
                let block = RenderBlock(state: try state(name), materials: materials)
                let face = try XCTUnwrap(block.groups.first?.choices.first?.model.faces.first)
                XCTAssertTrue(face.translucent)
                XCTAssertEqual(face.forceTranslucent, forced)
                XCTAssertEqual(block.surface(for: face), forced ? .translucent : expected, name)
                XCTAssertEqual(block.occlusion[3].isEmpty, forced || name != "stone", name)
            }
        }
    }

    private func state(_ name: String, _ properties: [String: String] = [:]) throws -> BlockState {
        let value = try BlockCatalog.resolve("minecraft:" + name)
        return BlockState(name: value.name, properties: value.properties.merging(properties) { _, new in new })
    }

    private func pair(_ a: BlockState, _ b: BlockState, materials: MaterialLibrary, axis: Int = 0, origin: BlockPosition = .init(x: 7, y: 8, z: 8)) throws
        -> [TerrainPacket]
    {
        var size = SIMD3<Int>(repeating: 1)
        size[axis] = 2
        let palette = a == b ? [a] : [a, b]
        let value = BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: [0, a == b ? 0 : 1], objects: [])
        let columns = try ClipboardColumns.build(value, at: origin)
        return columns.keys.sorted().map { address in
            TerrainMesher.build(columns[address]!, neighbors: columns.filter { $0.key != address }, materials: materials, merge: false)
        }
    }
}
