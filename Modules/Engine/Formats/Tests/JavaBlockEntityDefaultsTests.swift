import Formats
import Foundation
import WorldModel
import XCTest

final class JavaBlockEntityDefaultsTests: XCTestCase {
    func testEveryClientRegisteredBlockGetsItsExactTypeAndOrdinaryBlocksStayWithoutData() throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "java-block-entities", withExtension: "json", subdirectory: "Fixtures"))
        let reports = try JSONDecoder().decode([String: [String: [String]]].self, from: Data(contentsOf: file))
        let ordinary = try Set(BlockCatalog.shared.get().blocks.keys).subtracting(reports["3955"]!.values.flatMap { $0 })
        for (version, report) in reports {
            let number = try XCTUnwrap(Int(version))
            XCTAssertEqual(report.values.reduce(0) { $0 + $1.count }, number == 3700 ? 165 : 166)
            for (id, names) in report {
                for name in names {
                    let state = BlockState(name: name, properties: [:])
                    XCTAssertTrue(try JavaBlockEntityDefaults.containsData(in: [state]), name)
                    if name == "minecraft:moving_piston" {
                        XCTAssertThrowsError(try JavaBlockEntityDefaults.data(for: state, dataVersion: number))
                    } else {
                        let data = try XCTUnwrap(JavaBlockEntityDefaults.data(for: state, dataVersion: number), name)
                        XCTAssertEqual(data["id"], .string(id), name)
                        for axis in ["x", "y", "z"] { XCTAssertEqual(data[axis], .int(0), name) }
                    }
                }
            }
            for name in ordinary {
                XCTAssertFalse(try JavaBlockEntityDefaults.containsData(in: [BlockState(name: name, properties: [:])]), name)
                XCTAssertNil(try JavaBlockEntityDefaults.data(for: BlockState(name: name, properties: [:]), dataVersion: number), name)
            }
        }
    }

    func testConstructorDefaultsKeepTypesAndMeaningThatMinimalIdWouldLose() throws {
        for version in [3700, 3837, 3955] {
            func data(_ name: String) throws -> NBT {
                try XCTUnwrap(JavaBlockEntityDefaults.data(for: BlockState(identifier: name), dataVersion: version))
            }
            XCTAssertEqual(try data("hopper")["TransferCooldown"], .int(-1))
            XCTAssertEqual(try data("spawner")["Delay"], .short(20))
            XCTAssertEqual(try data("chiseled_bookshelf")["last_interacted_slot"], .int(-1))
            XCTAssertEqual(try data("chain_command_block")["auto"], .byte(1))
            XCTAssertEqual(try data("command_block")["auto"], .byte(0))
            XCTAssertEqual(try data("jigsaw")["final_state"], .string("minecraft:air"))
            XCTAssertEqual(try data("jigsaw")["pool"], .string("minecraft:empty"))
            XCTAssertEqual(try data("chest")["Items"], .list(type: 0, []))
            let sign = try data("oak_sign")
            for side in ["front_text", "back_text"] {
                XCTAssertEqual(sign[side]?["messages"], .list(type: 8, Array(repeating: .string("\"\""), count: 4)))
                XCTAssertEqual(sign[side]?["has_glowing_text"], .byte(0))
            }
            XCTAssertEqual(sign["is_waxed"], .byte(0))
            let hive = try data("beehive")
            XCTAssertEqual(hive[version < 3837 ? "Bees" : "bees"], .list(type: 0, []))
            XCTAssertNil(hive[version < 3837 ? "bees" : "Bees"])
        }
    }

    func testStateDependentDefaultsFollowExplicitValuesAndOmittedDefaults() throws {
        for version in [3700, 3837, 3955] {
            for mode in ["load", "save", "corner", "data"] {
                let state = try BlockState(identifier: "structure_block[mode=" + mode + "]")
                XCTAssertEqual(try JavaBlockEntityDefaults.data(for: state, dataVersion: version)?["mode"], .string(mode.uppercased()))
            }
            for triggered in ["true", "false"] {
                for orientation in [nil, "up_east", "north_up"] {
                    var properties = ["triggered": triggered]
                    if let orientation { properties["orientation"] = orientation }
                    let data = try JavaBlockEntityDefaults.data(for: BlockState(name: "minecraft:crafter", properties: properties), dataVersion: version)
                    XCTAssertEqual(data?["triggered"], .int(triggered == "true" ? 1 : 0))
                }
            }
            let state = BlockState(name: "minecraft:structure_block", properties: [:])
            XCTAssertEqual(try JavaBlockEntityDefaults.data(for: state, dataVersion: version)?["mode"], .string("LOAD"))
        }
    }

    func testUnverifiedVersionsInvalidStatesAndTransientBlocksRefuseWithoutInventingModData() throws {
        for version in [2860, 3465, 3954, 3956] {
            XCTAssertThrowsError(try JavaBlockEntityDefaults.data(for: BlockState(identifier: "chest"), dataVersion: version))
            XCTAssertNil(try JavaBlockEntityDefaults.data(for: BlockState(identifier: "stone"), dataVersion: version))
        }
        for version in [3700, 3837, 3955] {
            XCTAssertThrowsError(try JavaBlockEntityDefaults.data(for: BlockState(identifier: "chest[facing=up]"), dataVersion: version))
            XCTAssertThrowsError(try JavaBlockEntityDefaults.data(for: BlockState(identifier: "structure_block[mode=unknown]"), dataVersion: version))
            for name in ["mod:chest", "mod:oak_sign", "mod:stone", "minecraft:unknown_chest"] {
                XCTAssertNil(try JavaBlockEntityDefaults.data(for: BlockState(name: name, properties: [:]), dataVersion: version))
            }
        }
    }
}
