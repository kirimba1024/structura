import Formats
import Meshing
import TestSupport
import WorldModel
import XCTest

@testable import WorldModel

final class BlockEntityTypeTests: XCTestCase {
    func testTypesFollowTheBlockEntityRegistry() {
        func id(_ name: String) -> String { BlockEntityType.id(for: BlockState(name: name, properties: [:])) }
        XCTAssertEqual(id("minecraft:chest"), "minecraft:chest")
        XCTAssertEqual(id("minecraft:oak_wall_sign"), "minecraft:sign")
        XCTAssertEqual(id("minecraft:bamboo_wall_hanging_sign"), "minecraft:hanging_sign")
        XCTAssertEqual(id("minecraft:red_bed"), "minecraft:bed")
        XCTAssertEqual(id("minecraft:black_wall_banner"), "minecraft:banner")
        XCTAssertEqual(id("minecraft:skeleton_wall_skull"), "minecraft:skull")
        XCTAssertEqual(id("minecraft:player_head"), "minecraft:skull")
        XCTAssertEqual(id("minecraft:piston_head"), "minecraft:piston_head")
        XCTAssertEqual(id("minecraft:green_shulker_box"), "minecraft:shulker_box")
        XCTAssertEqual(id("minecraft:spawner"), "minecraft:mob_spawner")
        XCTAssertEqual(id("minecraft:moving_piston"), "minecraft:piston")
        XCTAssertEqual(id("minecraft:chain_command_block"), "minecraft:command_block")
        XCTAssertEqual(id("mymod:crate"), "mymod:crate")
    }

    func testStructureBlockDataWithoutIdGetsItsBlockType() throws {
        let root: NBT = .compound([
            "DataVersion": .int(3955), "size": .list(type: 3, [.int(2), .int(1), .int(1)]),
            "palette": .list(
                type: 10,
                [
                    .compound([
                        "Name": .string("minecraft:oak_wall_sign"), "Properties": .compound(["facing": .string("north"), "waterlogged": .string("false")]),
                    ]),
                    .compound(["Name": .string("minecraft:chest")]),
                ]),
            "blocks": .list(
                type: 10,
                [
                    .compound(["pos": .list(type: 3, [.int(0), .int(0), .int(0)]), "state": .int(0), "nbt": .compound(["front_text": .compound([:])])]),
                    .compound([
                        "pos": .list(type: 3, [.int(1), .int(0), .int(0)]), "state": .int(1),
                        "nbt": .compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, [])]),
                    ]),
                ]),
            "entities": .list(type: 10, []),
        ])
        let value = try StructureFormat.read(root)
        XCTAssertEqual(value.objects.map { $0.data["id"]?.text }, ["minecraft:sign", "minecraft:chest"])
        XCTAssertNotNil(value.objects[0].data["front_text"])
        var writer = NBTReader(try NBTWriter.encode(root))
        let streamed = try writer.readStructure()
        XCTAssertEqual(streamed.blocks?.count, 2)
        XCTAssertNil(streamed.root["blocks"])
        let fast = try StructureFormat.read(streamed.root, blocks: streamed.blocks)
        XCTAssertEqual(fast.indices, value.indices)
        XCTAssertEqual(fast.objects, value.objects)
        XCTAssertEqual(StructureFormat.fullRoot(streamed.root, blocks: streamed.blocks)["blocks"], root["blocks"])
    }
}
