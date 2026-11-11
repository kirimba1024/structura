import Formats
import TestSupport
import XCTest

@testable import Assets

final class ItemVisualModelTests: XCTestCase {
    func testSelectedClientResolvesNativeGuiTransformFlatLayersAndColors() throws {
        let objects = try XCTUnwrap(TestResources.java1211Materials().objects)
        XCTAssertTrue(objects.iconIssues.isEmpty, objects.iconIssues.joined(separator: "\n"))
        XCTAssertFalse(objects.itemVisuals["minecraft:heavy_core"]?.first?.elements.isEmpty ?? true)
        let stone = try XCTUnwrap(objects.itemVisuals["minecraft:stone"]?.first)
        XCTAssertEqual(stone.transform.rotation, SIMD3(30, 225, 0))
        XCTAssertEqual(stone.transform.scale, SIMD3(repeating: 0.625))
        XCTAssertFalse(stone.elements.isEmpty)
        XCTAssertFalse(stone.frontLight)
        let door = try XCTUnwrap(objects.itemVisuals["minecraft:acacia_door"]?.first)
        XCTAssertEqual(door.layers, ["item/acacia_door"])
        XCTAssertTrue(door.frontLight)
        let egg = try XCTUnwrap(objects.itemVisuals["minecraft:pig_spawn_egg"]?.first)
        XCTAssertEqual(egg.layers, ["item/spawn_egg", "item/spawn_egg_overlay"])
        XCTAssertEqual(Array(egg.tints.prefix(2)), [15_771_042, 14_377_823])
        XCTAssertTrue(objects.itemVisuals["minecraft:chest"]?.first?.special == true)
        XCTAssertNotNil(objects.atlas.icon("mob_effect/strength"))
    }

    func testForeignNamespacesUseTheirOwnModelTexturesGuiAndLayerTint() throws {
        let archive = try TestResources.archive([
            (
                "assets/workshop/models/item/gear.json",
                Data(
                    #"{"parent":"minecraft:item/generated","textures":{"layer0":"workshop:item/gear"},"display":{"gui":{"rotation":[0,0,90],"scale":[0.5,0.5,0.5]}}}"#
                        .utf8)
            ),
            ("assets/minecraft/models/item/generated.json", Data(#"{"parent":"builtin/generated","gui_light":"front"}"#.utf8)),
        ])
        let atlas = ObjectAtlas(
            width: 1, height: 1, pixels: [40, 80, 160, 255], tiles: ["workshop:item/gear": .init(origin: .zero, size: SIMD2(repeating: 1))])
        let value = try ItemTextureModels.load(archive, atlas: atlas, tints: ["workshop:gear": [0x80ffff]])
        XCTAssertTrue(value.issues.isEmpty)
        let model = try XCTUnwrap(value.visuals["workshop:gear"]?.first)
        XCTAssertEqual(model.layers, ["workshop:item/gear"])
        XCTAssertEqual(model.transform.rotation, SIMD3(0, 0, 90))
        XCTAssertEqual(model.tints, [0x80ffff])
        XCTAssertNil(value.visuals["minecraft:gear"])
    }

    func testMissingAndCyclicModelsRemainVisibleIssues() throws {
        let archive = try TestResources.archive([
            ("assets/mod/models/item/missing.json", Data(#"{"parent":"mod:item/absent"}"#.utf8)),
            ("assets/mod/models/item/cycle.json", Data(#"{"parent":"mod:item/cycle"}"#.utf8)),
        ])
        let atlas = ObjectAtlas(width: 1, height: 1, pixels: [0, 0, 0, 0], tiles: [:])
        let value = try ItemTextureModels.load(archive, atlas: atlas)
        XCTAssertTrue(value.visuals.isEmpty)
        XCTAssertEqual(value.issues.count, 2)
        XCTAssertTrue(value.issues.contains { $0.contains("cyclic") })
        XCTAssertTrue(value.issues.contains { $0.contains("absent") })
    }
}
