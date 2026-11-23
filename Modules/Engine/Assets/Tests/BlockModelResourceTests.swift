import Assets
import Meshing
import TestSupport
import WorldModel
import XCTest

final class BlockModelResourceTests: XCTestCase {
    func testBareFaceTextureKeysResolveInheritedAliasesAndKeepTranslucency() throws {
        let models = [
            "base":
                ##"{"textures":{"all":"#surface"},"elements":[{"from":[0,0,0],"to":[16,16,16],"faces":{"up":{"texture":"all"},"north":{"texture":"#all"}}}]}"##,
            "child": #"{"parent":"block/base","textures":{"surface":{"sprite":"minecraft:block/stone","force_translucent":true}}}"#,
        ]
        let materials = try library(states: ["test": #"{"variants":{"":{"model":"block/child"}}}"#], models: models)
        let model = try XCTUnwrap(materials.models?.groups(for: state("test"))?.first?.choices.first?.model)
        XCTAssertEqual(model.faces.count, 2)
        XCTAssertTrue(model.faces.allSatisfy { $0.texture == 1 && $0.translucent })
        XCTAssertTrue(model.occlusion.allSatisfy(\.isEmpty))
        XCTAssertFalse(model.missing)
    }

    func testBareAndPrefixedTextureCyclesFailWithoutUsingAnUnrelatedLayer() throws {
        for textures in [##"{"all":"#all"}"##, ##"{"all":"surface","surface":"#all"}"##] {
            let model = "{\"textures\":" + textures + ",\"elements\":[{\"from\":[0,0,0],\"to\":[16,16,16],\"faces\":{\"up\":{\"texture\":\"all\"}}}]}"
            XCTAssertThrowsError(try library(states: ["test": #"{"variants":{"":{"model":"block/test"}}}"#], models: ["test": model])) { error in
                XCTAssertTrue(error.localizedDescription.contains("Cyclic model texture reference"))
            }
        }
    }

    func testKnownEmptyVariantsAndMultipartStayEmptyWhileUnknownStatesRemainVisible() throws {
        let materials = try library(
            states: [
                "variant": #"{"variants":{"age=0":{"model":"block/empty"},"age=1":{"model":"block/solid"}}}"#,
                "multipart": #"{"multipart":[{"when":{"up":"true"},"apply":{"model":"block/solid"}}]}"#,
            ],
            models: ["empty": #"{"elements":[]}"#, "solid": #"{"elements":[{"from":[0,0,0],"to":[16,16,16],"faces":{"up":{"texture":"block/stone"}}}]}"#])
        let empty = state("variant", ["age": "0"])
        let noParts = state("multipart", ["up": "false"])
        let model = try XCTUnwrap(materials.models?.groups(for: empty)?.first?.choices.first?.model)
        XCTAssertTrue(model.faces.isEmpty)
        XCTAssertFalse(model.missing)
        XCTAssertEqual(materials.models?.groups(for: noParts)?.count, 0)
        for value in [empty, noParts] {
            let block = RenderBlock(state: value, materials: materials)
            XCTAssertTrue(block.isAir, value.identifier)
            XCTAssertNil(block.fallback)
            XCTAssertFalse(block.approximate)
            XCTAssertTrue(block.occlusion.allSatisfy(\.isEmpty))
        }
        for value in [state("variant", ["age": "2"]), state("unknown")] {
            let block = RenderBlock(state: value, materials: materials)
            XCTAssertFalse(block.isAir, value.identifier)
            XCTAssertNotNil(block.fallback)
            XCTAssertTrue(block.approximate)
        }
        for value in [state("variant", ["age": "1"]), state("multipart", ["up": "true"])] {
            let block = RenderBlock(state: value, materials: materials)
            XCTAssertFalse(block.isAir, value.identifier)
            XCTAssertNil(block.fallback)
            XCTAssertFalse(block.approximate)
        }
    }

    func testSpecialPortalGeometryReplacesOnlyEmptyModelsAndUsesItsOwnTexture() throws {
        let states = [
            "end_portal": #"{"variants":{"":{"model":"block/empty"}}}"#,
            "end_gateway": #"{"variants":{"":{"model":"block/empty"}}}"#,
        ]
        let materials = try library(
            states: states, models: ["empty": #"{"elements":[]}"#],
            layers: ["stone": 1, PortalResources.textureName: 2, PortalResources.gatewayTextureName: 3])
        for (name, count, texture) in [("end_portal", 2, UInt16(2)), ("end_gateway", 6, UInt16(3))] {
            let block = RenderBlock(state: state(name), materials: materials)
            let faces = block.groups.flatMap { $0.choices.flatMap { $0.model.faces } }
            XCTAssertEqual(faces.count, count, name)
            XCTAssertTrue(faces.allSatisfy { $0.texture == texture }, name)
            XCTAssertNil(block.fallback)
            XCTAssertFalse(block.approximate)
        }
        let override = try library(
            states: states,
            models: ["empty": #"{"elements":[{"from":[0,0,0],"to":[16,8,16],"faces":{"up":{"texture":"block/stone"}}}]}"#],
            layers: ["stone": 1, PortalResources.textureName: 2, PortalResources.gatewayTextureName: 3])
        for name in states.keys {
            let faces = try XCTUnwrap(override.models?.groups(for: state(name))).flatMap { $0.choices.flatMap { $0.model.faces } }
            XCTAssertEqual(faces.count, 1, name)
            XCTAssertEqual(faces.first?.texture, 1, name)
        }
    }

    func testMissingSpecialGeometryRemainsVisibleWithoutResourcesAndOnlyKnownPlantStagesStayEmpty() throws {
        let missing = #"{"variants":{"":{"model":"block/missing"}}}"#
        let materials = try library(
            states: [
                "chest": missing, "conduit": missing, "end_portal": missing, "end_gateway": missing,
                "pitcher_crop": #"{"variants":{"half=upper":{"model":"block/missing"},"half=lower":{"model":"block/missing"}}}"#,
            ],
            models: ["missing": "{}"])
        let model = try XCTUnwrap(materials.models?.groups(for: state("chest"))?.first?.choices.first?.model)
        XCTAssertTrue(model.faces.isEmpty)
        XCTAssertTrue(model.missing)
        let unsupported =
            ["chest", "conduit", "end_portal", "end_gateway"].map { state($0) } + [
                state("pitcher_crop", ["half": "lower", "age": "0"]), state("pitcher_crop", ["half": "upper", "age": "3"]),
            ]
        for value in unsupported {
            let block = RenderBlock(state: value, materials: materials)
            XCTAssertFalse(block.isAir, value.identifier)
            XCTAssertNotNil(block.fallback, value.identifier)
            XCTAssertTrue(block.approximate, value.identifier)
        }
        for age in ["0", "1", "2"] {
            let value = state("pitcher_crop", ["half": "upper", "age": age])
            let block = RenderBlock(state: value, materials: materials)
            XCTAssertTrue(block.isAir, value.identifier)
            XCTAssertNil(block.fallback, value.identifier)
            XCTAssertFalse(block.approximate, value.identifier)
        }
        let unmatched = RenderBlock(state: state("pitcher_crop", ["half": "unknown", "age": "0"]), materials: materials)
        XCTAssertFalse(unmatched.isAir)
        XCTAssertNotNil(unmatched.fallback)
        XCTAssertTrue(unmatched.approximate)
    }

    func testOverlappingVariantsStayVisibleWithoutSelectingBySpecificityOrJSONOrder() throws {
        let solid = #"{"elements":[{"from":[0,0,0],"to":[16,16,16],"faces":{"up":{"texture":"block/stone"}}}]}"#
        let selectors = [
            "\"\":{\"model\":\"block/solid\"},\"facing=north\":{\"model\":\"block/empty\"}",
            "\"facing=north\":{\"model\":\"block/empty\"},\"\":{\"model\":\"block/solid\"}",
            "\"facing=north\":{\"model\":\"block/solid\"},\"powered=true\":{\"model\":\"block/empty\"}",
            "\"powered=true\":{\"model\":\"block/empty\"},\"facing=north\":{\"model\":\"block/solid\"}",
        ]
        let value = state("test", ["facing": "north", "powered": "true"])
        for selector in selectors {
            let materials = try library(states: ["test": "{\"variants\":{" + selector + "}}"], models: ["solid": solid, "empty": #"{"elements":[]}"#])
            XCTAssertNil(materials.models?.groups(for: value))
            let block = RenderBlock(state: value, materials: materials)
            XCTAssertFalse(block.isAir)
            XCTAssertTrue(block.approximate)
            XCTAssertTrue(block.ambiguousModel)
            XCTAssertNotNil(block.fallback)
            XCTAssertEqual(value.properties, ["facing": "north", "powered": "true"])
            let column = ChunkColumn(
                address: .init(x: 0, z: 0), dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [value], indices: Array(repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0)
            let packet = TerrainMesher.build(column, neighbors: [:], materials: materials)
            XCTAssertFalse(packet.opaque.isEmpty)
            XCTAssertTrue(packet.issues.contains { $0.contains("Ambiguous block model") && $0.contains(value.identifier) })
        }
    }

    func testWeightedChoicesAndMatchingMultipartKeepTheirSeparateMeanings() throws {
        let model = #"{"elements":[{"from":[0,0,0],"to":[16,16,16],"faces":{"up":{"texture":"block/stone"}}}]}"#
        let choices = #"[{"model":"block/solid","weight":2},{"model":"block/empty","weight":3}]"#
        let materials = try library(
            states: [
                "variant": "{\"variants\":{\"facing=north\":" + choices + "}}",
                "multipart": "{\"multipart\":[{\"apply\":" + choices + "},{\"when\":{\"facing\":\"north\"},\"apply\":{\"model\":\"block/solid\"}}]}",
            ], models: ["solid": model, "empty": #"{"elements":[]}"#])
        let variant = try XCTUnwrap(materials.models?.groups(for: state("variant", ["facing": "north"])))
        XCTAssertEqual(variant.count, 1)
        XCTAssertEqual(variant[0].choices.map(\.weight), [2, 3])
        XCTAssertEqual(variant[0].totalWeight, 5)
        let multipart = try XCTUnwrap(materials.models?.groups(for: state("multipart", ["facing": "north"])))
        XCTAssertEqual(multipart.count, 2)
        XCTAssertEqual(multipart.map(\.choices.count), [2, 1])
        XCTAssertFalse(RenderBlock(state: state("multipart", ["facing": "north"]), materials: materials).approximate)
    }

    func testAmbientOcclusionInheritsFromParentAndAllowsAnExplicitChildOverride() throws {
        let base = #"{"ambientocclusion":false,"elements":[{"from":[0,0,0],"to":[16,16,16],"faces":{"up":{"texture":"block/stone","cullface":"up"}}}]}"#
        let materials = try library(
            states: ["inherited": #"{"variants":{"":{"model":"block/inherited"}}}"#, "enabled": #"{"variants":{"":{"model":"block/enabled"}}}"#],
            models: ["base": base, "inherited": #"{"parent":"block/base"}"#, "enabled": #"{"parent":"block/inherited","ambientocclusion":true}"#])
        let inherited = try XCTUnwrap(materials.models?.groups(for: state("inherited"))?.first?.choices.first?.model)
        let enabled = try XCTUnwrap(materials.models?.groups(for: state("enabled"))?.first?.choices.first?.model)
        XCTAssertFalse(inherited.ambientOcclusion)
        XCTAssertTrue(enabled.ambientOcclusion)
        XCTAssertEqual(inherited.faces.count, enabled.faces.count)
        XCTAssertTrue(inherited.faces.allSatisfy { $0.lightCoordinates == nil })
        let point = BlockPosition(x: 8, y: 8, z: 8)
        for (name, expected) in [("inherited", UInt32(0)), ("enabled", UInt32(0x0080_8000))] {
            let columns = MeshColumnsFixture.columns([point: state(name)], around: point) {
                $0.y == point.y + 1 && $0.x == point.x + 1 ? 0xf0 : 0
            }
            let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials, merge: false)
            XCTAssertEqual(try XCTUnwrap(packet.opaque.first).savedLight, expected, name)
        }
    }

    func testPartialFaceLightCoordinatesUseGeometryAndIgnoreTextureRotationAndUVLock() throws {
        let faces = #"{"east":{"texture":"block/stone","cullface":"east","uv":[3,2,14,13],"rotation":90}}"#
        let slab = "{\"elements\":[{\"from\":[0,0,0],\"to\":[16,8,16],\"faces\":" + faces + "}]}"
        for rotation in [0, 90, 180, 270] {
            for uvlock in [false, true] {
                let application = "{\"model\":\"block/slab\",\"y\":\(rotation),\"uvlock\":\(uvlock)}"
                let materials = try library(states: ["test": "{\"variants\":{\"\":\(application)}}"], models: ["slab": slab])
                let model = try XCTUnwrap(materials.models?.groups(for: state("test"))?.first?.choices.first?.model)
                let face = try XCTUnwrap(model.faces.first)
                let coordinates = try XCTUnwrap(face.lightCoordinates)
                XCTAssertEqual(coordinates.count, 4)
                XCTAssertFalse(model.approximateLighting)
                for (actual, expected) in zip(coordinates.map(\.x).sorted(), [Float(0), 0, 1, 1]) {
                    XCTAssertEqual(actual, expected, accuracy: 0.0001)
                }
                let heights = coordinates.map(\.y).sorted()
                XCTAssertTrue(heights == [0, 0, 0.5, 0.5] || heights == [0.5, 0.5, 1, 1])
            }
        }
    }

    func testNonAxisAlignedLightRemainsAnExplicitApproximationWithoutLosingGeometry() throws {
        let tilted =
            #"{"elements":[{"from":[0,0,0],"to":[16,8,16],"rotation":{"origin":[8,8,8],"axis":"z","angle":22.5},"faces":{"east":{"texture":"block/stone"}}}]}"#
        let materials = try library(states: ["test": #"{"variants":{"":{"model":"block/tilted"}}}"#], models: ["tilted": tilted])
        let model = try XCTUnwrap(materials.models?.groups(for: state("test"))?.first?.choices.first?.model)
        XCTAssertEqual(model.faces.count, 1)
        XCTAssertTrue(model.approximateLighting)
        let point = BlockPosition(x: 8, y: 8, z: 8)
        let columns = MeshColumnsFixture.columns([point: state("test")], around: point) { _ in 0xf0 }
        let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials)
        XCTAssertFalse(packet.opaque.isEmpty)
        XCTAssertTrue(packet.issues.contains(TerrainPacket.unverifiedLightingIssue))
        XCTAssertTrue(packet.issues.contains(TerrainPacket.approximateModelLightingIssue(for: "minecraft:test")))
    }

    private func state(_ name: String, _ properties: [String: String] = [:]) -> BlockState {
        BlockState(name: "minecraft:" + name, properties: properties)
    }

    private func library(states: [String: String], models: [String: String], layers: [String: UInt16] = ["stone": 1]) throws -> MaterialLibrary {
        var files: [String: Data] = [:]
        for (name, value) in states { files["assets/minecraft/blockstates/" + name + ".json"] = Data(value.utf8) }
        for (name, value) in models { files["assets/minecraft/models/block/" + name + ".json"] = Data(value.utf8) }
        let result = try BlockModelLoader(layers: layers, opaque: Set(layers.values)) { files[$0] }
            .load(states: states.keys.map { "assets/minecraft/blockstates/" + $0 + ".json" })
        let textures = (0...Int(layers.values.max() ?? 0)).map {
            TexturePixels(name: "test/\($0)", rgba: Array(repeating: 255, count: TexturePixels.byteCount))
        }
        return MaterialLibrary(textures: textures, layers: layers, models: result)
    }
}
