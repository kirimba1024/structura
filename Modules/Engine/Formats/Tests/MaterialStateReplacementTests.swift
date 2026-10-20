import WorldModel
import XCTest

@testable import Formats

final class MaterialStateReplacementTests: XCTestCase {
    func testEveryCompatiblePropertySurvivesAndExplicitTargetValuesWin() throws {
        for version in [3700, 3837, 3955] {
            let registry = try JavaBlockRegistry.schema(dataVersion: version)
            for distance in 1...7 {
                for persistent in ["false", "true"] {
                    let old = BlockState(
                        name: "minecraft:oak_leaves", properties: ["distance": "\(distance)", "persistent": persistent, "waterlogged": "true"])
                    let target = try registry.replacingMaterial(of: old, with: BlockState(identifier: "spruce_leaves"))
                    XCTAssertEqual(target.name, "minecraft:spruce_leaves")
                    XCTAssertEqual(target.properties, old.properties)
                    let override = try registry.replacingMaterial(of: old, with: BlockState(identifier: "spruce_leaves[persistent=false,distance=7]"))
                    XCTAssertEqual(override.properties, ["distance": "7", "persistent": "false", "waterlogged": "true"])
                }
            }
            for facing in ["north", "east", "south", "west"] {
                for half in ["top", "bottom"] {
                    let old = try BlockCatalog.resolve("oak_stairs[facing=\(facing),half=\(half),shape=inner_left,waterlogged=true]")
                    XCTAssertEqual(try registry.replacingMaterial(of: old, with: BlockState(identifier: "spruce_stairs")).properties, old.properties)
                }
            }
            for axis in ["x", "y", "z"] {
                let old = try BlockCatalog.resolve("oak_log[axis=\(axis)]")
                XCTAssertEqual(try registry.replacingMaterial(of: old, with: BlockState(identifier: "spruce_log")).properties, old.properties)
            }
        }
    }

    func testUnknownSchemasPropertiesAndNamespacesFailWithoutGuessing() throws {
        let old = try BlockCatalog.resolve("oak_leaves[persistent=true]")
        let target = try BlockState(identifier: "spruce_leaves")
        XCTAssertThrowsError(try JavaBlockRegistry.schema(dataVersion: 3465).replacingMaterial(of: old, with: target))
        let registry = try JavaBlockRegistry.schema(dataVersion: 3955)
        for source in [
            BlockState(name: old.name, properties: ["distance": "8"]), BlockState(name: old.name, properties: ["mod:unknown": "keep"]),
            BlockState(name: "mod:oak_leaves", properties: old.properties),
        ] {
            XCTAssertThrowsError(try registry.replacingMaterial(of: source, with: target))
        }
        for replacement in ["spruce_leaves[distance=8]", "spruce_leaves[unknown=true]", "mod:spruce_leaves"] {
            XCTAssertThrowsError(try registry.replacingMaterial(of: old, with: BlockState(identifier: replacement)))
        }
    }

    func testTargetDefaultsComeFromTheDestinationVersion() throws {
        let old = BlockState(name: "minecraft:source", properties: ["shared": "kept"])
        let definitions = [
            old.name: BlockCatalog.Definition(defaults: ["shared": "old"], properties: ["shared": ["old", "kept"]]),
            "minecraft:target": BlockCatalog.Definition(
                defaults: ["shared": "default", "local": "historical"],
                properties: ["shared": ["default", "kept"], "local": ["historical"]]),
        ]
        let registry = JavaBlockRegistry.Schema(dataVersion: 3700, names: Set(definitions.keys), definitions: definitions)
        XCTAssertEqual(
            try registry.replacingMaterial(of: old, with: BlockState(identifier: "target")).properties,
            ["shared": "kept", "local": "historical"])
    }

    func testDamagedKnownContentFieldsAreRefusedWithoutCoercingTheirTypes() throws {
        for version in [3700, 3955] {
            let old = try BlockCatalog.resolve("red_shulker_box")
            let target = try BlockCatalog.resolve("blue_shulker_box")
            let key = version >= ItemStackSchema.componentsVersion ? "count" : "Count"
            let item: [String: NBT] = ["Slot": .byte(0), "id": .string("minecraft:diamond"), key: key == "count" ? .int(3) : .byte(3)]
            let root: [String: NBT] = ["id": .string("minecraft:shulker_box"), "x": .int(0), "y": .int(0), "z": .int(0)]
            let damaged = [
                item.merging(["Slot": .float(0)]) { _, value in value },
                item.merging(["id": .int(3)]) { _, value in value },
                item.merging([key: .float(3)]) { _, value in value },
                item.merging([key: key == "count" ? .int(0) : .byte(0)]) { _, value in value },
                item.merging(["components": .string("unknown")]) { _, value in value },
            ]
            for fields in damaged {
                let data = NBT.compound(root.merging(["Items": .list(type: 10, [.compound(fields)])]) { _, value in value })
                XCTAssertThrowsError(try MaterialBlockEntity.validate(BlockEntity(position: .zero, data: data), from: old, to: target, dataVersion: version))
            }
            for items in [NBT.string("unknown"), .list(type: 10, [.compound(item), .compound(item)])] {
                let data = NBT.compound(root.merging(["Items": items]) { _, value in value })
                XCTAssertThrowsError(try MaterialBlockEntity.validate(BlockEntity(position: .zero, data: data), from: old, to: target, dataVersion: version))
            }
            let banner = try BlockCatalog.resolve("white_banner")
            let blue = try BlockCatalog.resolve("blue_banner")
            let patterns = version >= ItemStackSchema.componentsVersion ? "patterns" : "Patterns"
            let data: NBT = .compound([
                "id": .string("minecraft:banner"), "x": .int(0), "y": .int(0), "z": .int(0),
                patterns: .list(
                    type: 10,
                    [
                        .compound([
                            version >= ItemStackSchema.componentsVersion ? "pattern" : "Pattern": .string("stripe"),
                            version >= ItemStackSchema.componentsVersion ? "color" : "Color": .float(1),
                        ])
                    ]),
            ])
            XCTAssertThrowsError(try MaterialBlockEntity.validate(BlockEntity(position: .zero, data: data), from: banner, to: blue, dataVersion: version))
        }
    }
}
