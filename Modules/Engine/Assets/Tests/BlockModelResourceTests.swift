import Assets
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
