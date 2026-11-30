import Assets
import MapsCore
import Meshing
import RenderStyle
import Streaming
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

final class ModelTests: XCTestCase {
    private let address = ColumnAddress(x: 0, z: 0)
    private let cube = """
        {"textures":{"all":"minecraft:block/stone"},"elements":[{"from":[0,0,0],"to":[16,16,16],"faces":{
        "west":{"texture":"#all","cullface":"west"},"east":{"texture":"#all","cullface":"east"},
        "down":{"texture":"#all","cullface":"down"},"up":{"texture":"#all","cullface":"up"},
        "north":{"texture":"#all","cullface":"north"},"south":{"texture":"#all","cullface":"south"}}}]}
        """

    private func library(states: [String: String], models: [String: String]) throws -> MaterialLibrary {
        var files: [String: Data] = [:]
        for (name, value) in states { files["assets/minecraft/blockstates/\(name).json"] = Data(value.utf8) }
        for (name, value) in models { files["assets/minecraft/models/block/\(name).json"] = Data(value.utf8) }
        let loader = BlockModelLoader(layers: ["stone": 1, "snow": 2], opaque: [1, 2]) { files[$0] }
        let result = try loader.load(states: states.keys.map { "assets/minecraft/blockstates/\($0).json" })
        let tiles = ["missing", "stone", "snow"].map { TexturePixels(name: $0, rgba: [UInt8](repeating: 255, count: 1024)) }
        return MaterialLibrary(textures: tiles, layers: ["stone": 1, "snow": 2], models: result)
    }

    func testInheritanceTextureReferencesAndCubeFastPath() throws {
        XCTAssertEqual(MemoryLayout<ModelQuad>.stride, 96)
        let materials = try library(
            states: ["snow_block": "{\"variants\":{\"\":{\"model\":\"block/snow\"}}}"],
            models: [
                "cube": cube, "snow": "{\"parent\":\"block/cube\",\"textures\":{\"all\":\"#snow\",\"snow\":\"block/snow\"}}",
            ])
        let model = try XCTUnwrap(materials.models?.groups(for: BlockState(name: "minecraft:snow_block", properties: [:]))?.first?.choices.first?.model)
        XCTAssertEqual(model.faces.count, 6)
        XCTAssertTrue(model.faces.allSatisfy { $0.texture == 2 && $0.shape == 0 })
        XCTAssertTrue(model.occlusion.allSatisfy { $0 == .full })
        XCTAssertFalse(model.missing)
        XCTAssertEqual(materials.models?.quads.count, 0)
    }

    func testMultipartNestedConditionsAndStateVariants() throws {
        let states = [
            "fence": """
            {"multipart":[{"apply":{"model":"block/cube"}},
            {"when":{"OR":[{"north":"true"},{"AND":[{"east":"true"},{"waterlogged":"false"}]}]},"apply":{"model":"block/cube","y":90}}]}
            """,
            "variant": "{\"variants\":{\"snowy=false\":{\"model\":\"block/cube\"},\"snowy=true\":{\"model\":\"block/snow\"}}}",
        ]
        let materials = try library(states: states, models: ["cube": cube, "snow": "{\"parent\":\"block/cube\",\"textures\":{\"all\":\"block/snow\"}}"])
        func count(_ props: [String: String]) -> Int? { materials.models?.groups(for: BlockState(name: "minecraft:fence", properties: props))?.count }
        XCTAssertEqual(count([:]), 1)
        XCTAssertEqual(count(["north": "true"]), 2)
        XCTAssertEqual(count(["east": "true", "waterlogged": "false"]), 2)
        XCTAssertEqual(count(["east": "true", "waterlogged": "true"]), 1)
        let variants = try XCTUnwrap(materials.models?.groups(for: BlockState(name: "minecraft:variant", properties: ["snowy": "true"])))
        XCTAssertEqual(variants.count, 1)
        XCTAssertEqual(variants[0].choices[0].model.faces[0].texture, 2)
        let clear = try XCTUnwrap(materials.models?.groups(for: BlockState(name: "minecraft:variant", properties: ["snowy": "false"])))
        XCTAssertEqual(clear.count, 1)
        XCTAssertEqual(clear[0].choices[0].model.faces[0].texture, 1)
    }

    func testHalfBlockDoesNotHideUncoveredNeighborFace() throws {
        let slab = cube.replacingOccurrences(of: "[16,16,16]", with: "[16,8,16]")
        let materials = try library(
            states: [
                "stone": "{\"variants\":{\"\":{\"model\":\"block/cube\"}}}",
                "slab": "{\"variants\":{\"\":{\"model\":\"block/slab\"}}}",
            ], models: ["cube": cube, "slab": slab])
        let slabState = BlockState(name: "minecraft:slab", properties: [:])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let half = RenderBlock(state: slabState, materials: materials)
        XCTAssertEqual(half.occlusion[2], .full)
        XCTAssertTrue(half.occlusion[3].isEmpty)
        XCTAssertFalse(half.occlusion[0].contains(.full))
        let left = column(at: address, state: stone, x: 15)
        let right = column(at: address.offset(1, 0), state: slabState, x: 0)
        let a = TerrainMesher.build(left, neighbors: [right.address: right], materials: materials)
        let b = TerrainMesher.build(right, neighbors: [left.address: left], materials: materials)
        XCTAssertEqual(a.opaque.count, 6)
        XCTAssertEqual(b.opaque.count, 5)
        XCTAssertTrue(a.opaque.contains { ($0.surface >> 16) & 7 == 1 })
        XCTAssertFalse(b.opaque.contains { ($0.surface >> 16) & 7 == 0 })
    }

    func testRotationMovesCullFaceAndUVLockRestoresWorldOrientation() throws {
        let model =
            "{\"elements\":[{\"from\":[0,0,0],\"to\":[16,16,16],\"faces\":{\"up\":{\"texture\":\"block/stone\",\"cullface\":\"up\"},\"north\":{\"texture\":\"block/stone\",\"cullface\":\"north\"}}}]}"
        let materials = try library(
            states: [
                "locked": "{\"variants\":{\"\":{\"model\":\"block/test\",\"y\":90,\"uvlock\":true}}}",
                "unlocked": "{\"variants\":{\"\":{\"model\":\"block/test\",\"y\":90}}}",
            ], models: ["test": model])
        let locked = try XCTUnwrap(materials.models?.groups(for: BlockState(name: "minecraft:locked", properties: [:]))?.first?.choices[0].model)
        let unlocked = try XCTUnwrap(materials.models?.groups(for: BlockState(name: "minecraft:unlocked", properties: [:]))?.first?.choices[0].model)
        XCTAssertEqual(Set(locked.faces.compactMap(\.cull)), Set([1, 3]))
        let l = try XCTUnwrap(locked.faces.first { $0.direction == 3 })
        let u = try XCTUnwrap(unlocked.faces.first { $0.direction == 3 })
        let lq = materials.models!.quads[Int(l.shape) - 2]
        let uq = materials.models!.quads[Int(u.shape) - 2]
        XCTAssertNotEqual(lq.uv0, uq.uv0)
        for (p, uv) in [(lq.p0, lq.uv0), (lq.p1, lq.uv1), (lq.p2, lq.uv2), (lq.p3, lq.uv3)] {
            XCTAssertEqual(p.x, uv.x, accuracy: 0.0001)
            XCTAssertEqual(p.z, uv.y, accuracy: 0.0001)
        }
    }

    func testElementRotationRescaleAndWeightedChoiceAreDeterministic() throws {
        let tilted = """
            {"elements":[{"from":[0,0,8],"to":[16,16,8],"rotation":{"origin":[8,8,8],"axis":"y","angle":45,"rescale":true},
              "faces":{"north":{"texture":"block/stone"}}}]}
            """
        let materials = try library(
            states: ["plant": "{\"variants\":{\"\":[{\"model\":\"block/tilted\",\"weight\":1},{\"model\":\"block/cube\",\"weight\":3}]}}"],
            models: ["cube": cube, "tilted": tilted])
        let group = try XCTUnwrap(materials.models?.groups(for: BlockState(name: "minecraft:plant", properties: [:]))?.first)
        XCTAssertEqual(group.totalWeight, 4)
        XCTAssertEqual(group.choose(0).faces.count, 1)
        XCTAssertEqual(group.choose(1).faces.count, 6)
        let shape = group.choose(0).faces[0].shape
        let quad = materials.models!.quads[Int(shape) - 2]
        XCTAssertEqual(quad.p0.x, 1, accuracy: 0.0001)
        XCTAssertEqual(quad.p1.x, 0, accuracy: 0.0001)
        XCTAssertEqual(quad.p0.z, 0, accuracy: 0.0001)
        XCTAssertEqual(quad.p1.z, 1, accuracy: 0.0001)
        XCTAssertEqual(TerrainMesher.seed(x: -16, y: 73, z: 9), TerrainMesher.seed(x: -16, y: 73, z: 9))
        let cell = column(at: address, state: BlockState(name: "minecraft:plant", properties: [:]), x: 4)
        let first = TerrainMesher.build(cell, neighbors: [:], materials: materials)
        let second = TerrainMesher.build(cell, neighbors: [:], materials: materials)
        XCTAssertEqual(first.opaque.map(\.shape), second.opaque.map(\.shape))
        let record = try XCTUnwrap(TerrainPacketCodec.encode(first))
        let restored = try TerrainPacketCodec.decode(record, address: address, layerCount: 3, modelCount: materials.models!.quads.count)
        XCTAssertEqual(first.opaque.map(\.shape), restored.opaque.map(\.shape))
    }

    func testVanillaBlockstateAndElementRotationConventions() {
        let north = SIMD3<Float>(0, 0, -1)
        XCTAssertEqual(ModelGeometry.direction(ModelGeometry.turn(north, x: 90, y: 0)), 2)
        XCTAssertEqual(ModelGeometry.direction(ModelGeometry.turn(north, x: 270, y: 0)), 3)
        XCTAssertEqual(ModelGeometry.direction(ModelGeometry.turn(north, x: 0, y: 90)), 1)
        XCTAssertEqual(ModelGeometry.direction(ModelGeometry.rotate(north, axis: 1, degrees: 90)), 0)
        XCTAssertEqual(ModelGeometry.direction(ModelGeometry.turn(SIMD3(0, 1, 0), x: 90, y: 90)), 1)
    }

    func testModernElementRotationsUseXYZOrderAndLegacyFieldsTakePrecedence() throws {
        func rotation(_ fields: String) throws -> ModelElement.Rotation {
            try JSONDecoder().decode(ModelElement.Rotation.self, from: Data((#"{"origin":[8,8,8],"# + fields + "}").utf8))
        }
        let multiple = try rotation(#""x":90,"y":90,"z":90"#)
        let turned = multiple.rotate(SIMD3(1, 2, 3))
        XCTAssertEqual(turned.x, 3, accuracy: 0.0001)
        XCTAssertEqual(turned.y, 2, accuracy: 0.0001)
        XCTAssertEqual(turned.z, -1, accuracy: 0.0001)
        let legacy = try rotation(#""axis":"x","angle":90,"x":90,"y":90,"z":90"#)
        let old = legacy.rotate(SIMD3(1, 2, 3))
        XCTAssertEqual(old.x, 1, accuracy: 0.0001)
        XCTAssertEqual(old.y, -3, accuracy: 0.0001)
        XCTAssertEqual(old.z, 2, accuracy: 0.0001)
        let arbitrary = try rotation(#""axis":"y","angle":-67.5"#)
        XCTAssertEqual(arbitrary.rotate(SIMD3(1, 0, 0)).x, 0.38268343, accuracy: 0.0001)
        XCTAssertThrowsError(try rotation(#""axis":"y","angle":90,"rescale":true"#))
        XCTAssertThrowsError(try rotation(#""angle":45"#))
        XCTAssertThrowsError(try rotation(#""x":1e308"#))
    }

    func testModernTextureObjectsPreserveAlphaAndDoNotOccludeNeighbors() throws {
        let model = cube.replacingOccurrences(
            of: #""all":"minecraft:block/stone""#,
            with: #""all":{"sprite":"minecraft:block/stone","force_translucent":true}"#)
        let materials = try library(states: ["test": #"{"variants":{"":{"model":"block/test"}}}"#], models: ["test": model])
        let state = BlockState(name: "minecraft:test", properties: [:])
        let baked = try XCTUnwrap(materials.models?.groups(for: state)?.first?.choices.first?.model)
        XCTAssertTrue(baked.faces.allSatisfy(\.translucent))
        XCTAssertTrue(baked.occlusion.allSatisfy(\.isEmpty))
        let packet = TerrainMesher.build(column(at: address, state: state, x: 4), neighbors: [:], materials: materials)
        XCTAssertTrue(packet.opaque.isEmpty)
        XCTAssertEqual(packet.translucent.count, 6)
        XCTAssertTrue(packet.translucent.allSatisfy { ($0.surface >> 19 & RenderPreserveTextureAlpha) != 0 })
        let raw = try XCTUnwrap(TerrainPacketCodec.encode(packet))
        let decoded = try TerrainPacketCodec.decode(raw, address: address, layerCount: 3)
        XCTAssertEqual(decoded.translucent.map(\.surface), packet.translucent.map(\.surface))
    }

    func testModernZDispatchAndShadeOverrideKeepGeometryAndLightingIndependent() throws {
        let model = #"{"elements":[{"from":[0,0,0],"to":[16,8,16],"shade_direction_override":"up","faces":{"up":{"texture":"block/stone","cullface":"up"}}}]}"#
        let materials = try library(states: ["test": #"{"variants":{"":{"model":"block/test","z":90,"uvlock":true}}}"#], models: ["test": model])
        let face = try XCTUnwrap(materials.models?.groups(for: BlockState(name: "minecraft:test", properties: [:]))?.first?.choices.first?.model.faces.first)
        XCTAssertEqual(face.direction, 1)
        let quad = try XCTUnwrap(materials.models?.quads[Int(face.shape) - 2])
        XCTAssertEqual(quad.p0.w, 1)
        XCTAssertEqual(quad.p0.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(quad.p1.x, 0.5, accuracy: 0.0001)
    }

    func testWaterLevelsAndBubbleColumnsDoNotCreateInternalWalls() {
        let materials = MaterialLibrary(textures: [], layers: ["water_still": 1])
        let left = column(at: address, state: BlockState(name: "minecraft:water", properties: ["level": "0"]), x: 15)
        for state in [
            BlockState(name: "minecraft:water", properties: ["level": "4"]),
            BlockState(name: "minecraft:bubble_column", properties: ["drag": "false"]),
        ] {
            let right = column(at: address.offset(1, 0), state: state, x: 0)
            let a = TerrainMesher.build(left, neighbors: [right.address: right], materials: materials)
            let b = TerrainMesher.build(right, neighbors: [left.address: left], materials: materials)
            XCTAssertEqual(a.translucent.count, 5)
            XCTAssertEqual(b.translucent.count, 5)
            XCTAssertFalse(a.translucent.contains { ($0.surface >> 16) & 7 == 1 })
            XCTAssertFalse(b.translucent.contains { ($0.surface >> 16) & 7 == 0 })
        }
    }

    func testVanillaInvertedInnerFacesArePreserved() throws {
        let inverted = cube.replacingOccurrences(of: "[0,0,0]", with: "[15.998,0.002,0.002]")
            .replacingOccurrences(of: "[16,16,16]", with: "[0.002,15.998,15.998]")
        let materials = try library(states: ["vault": "{\"variants\":{\"\":{\"model\":\"block/inside\"}}}"], models: ["inside": inverted])
        let model = try XCTUnwrap(materials.models?.groups(for: BlockState(name: "minecraft:vault", properties: [:]))?.first?.choices[0].model)
        XCTAssertEqual(model.faces.count, 6)
        XCTAssertFalse(model.missing)
        XCTAssertTrue(model.occlusion.allSatisfy(\.isEmpty))
    }

    func testStateTintAndSharedGeometry() throws {
        let slab = cube.replacingOccurrences(of: "[16,16,16]", with: "[16,8,16]")
        let materials = try library(
            states: [
                "stone_slab": "{\"variants\":{\"\":{\"model\":\"block/slab\"}}}",
                "snow_slab": "{\"variants\":{\"\":{\"model\":\"block/snow_slab\"}}}",
            ],
            models: [
                "slab": slab,
                "snow_slab": "{\"parent\":\"block/slab\",\"textures\":{\"all\":\"block/snow\"}}",
            ])
        let a = materials.models!.groups(for: BlockState(name: "minecraft:stone_slab", properties: [:]))![0].choices[0].model
        let b = materials.models!.groups(for: BlockState(name: "minecraft:snow_slab", properties: [:]))![0].choices[0].model
        XCTAssertEqual(a.faces.map(\.shape), b.faces.map(\.shape))
        XCTAssertNotEqual(a.faces.map(\.texture), b.faces.map(\.texture))
        func wire(_ power: String) -> UInt32 { materials.material(BlockState(name: "minecraft:redstone_wire", properties: ["power": power])).tint }
        XCTAssertEqual(wire("0") & 0xffff00, 0)
        XCTAssertEqual(wire("15") & 255, 255)
        XCTAssertGreaterThan(wire("15") & 255, wire("0") & 255)
        XCTAssertEqual(wire("99"), wire("15"))
    }

    func testCyclicModelsAndTexturesFailClearly() {
        let state = ["test": "{\"variants\":{\"\":{\"model\":\"block/a\"}}}"]
        XCTAssertThrowsError(try library(states: state, models: ["a": "{\"parent\":\"block/b\"}", "b": "{\"parent\":\"block/a\"}"]))
        XCTAssertThrowsError(try library(states: state, models: ["a": cube.replacingOccurrences(of: "minecraft:block/stone", with: "#all")]))
    }

    private func column(at address: ColumnAddress, state: BlockState, x: Int) -> ChunkColumn {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[x + 4 * 16 + 3 * 256] = 1
        let page = SectionPage(y: 0, palette: [BlockState(name: "minecraft:air", properties: [:]), state], indices: indices)
        return ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 7)
    }
}
