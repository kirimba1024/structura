import Formats
import Foundation
import WorldModel
import XCTest

final class LegacySchematicEncodingTests: XCTestCase {
    func testDifferentNumericAliasesShareOnePaletteEntry() throws {
        let value = try LegacySchematic.read(source([0, 0, 53, 53], metadata: [0, 15, 0, 15], size: SIMD3(4, 1, 1)))
        XCTAssertEqual(value.palette.count, 2)
        XCTAssertEqual(value.indices, [0, 0, 1, 1])
        XCTAssertEqual(value.palette[0], .air)
        XCTAssertEqual(value.palette[1], try LegacySchematic.state(53, data: 0))
    }

    func testEveryLegacyDoorCombinesBothHalvesAndWritesTheSameNumericData() throws {
        for id: UInt8 in [64, 71, 193, 194, 195, 196, 197] {
            for lower: UInt8 in 0..<8 {
                for upper: UInt8 in 8..<12 {
                    let value = try LegacySchematic.read(source([id, id], metadata: [lower, upper], size: SIMD3(1, 2, 1)))
                    let bottom = try XCTUnwrap(value.state(.zero))
                    let top = try XCTUnwrap(value.state(.init(x: 0, y: 1, z: 0)))
                    XCTAssertEqual(bottom.name, top.name)
                    for key in ["facing", "open"] {
                        XCTAssertEqual(bottom.properties[key], try LegacySchematic.state(Int(id), data: Int(lower)).properties[key])
                    }
                    for key in ["hinge", "powered"] {
                        XCTAssertEqual(bottom.properties[key], try LegacySchematic.state(Int(id), data: Int(upper)).properties[key])
                    }
                    XCTAssertEqual(bottom.properties.filter { $0.key != "half" }, top.properties.filter { $0.key != "half" })
                    let encoded = try LegacySchematic.root(value)
                    XCTAssertEqual(encoded["Blocks"], .bytes(Data([id, id])))
                    XCTAssertEqual(encoded["Data"], .bytes(Data([lower, upper])))
                    let restored = try LegacySchematic.read(encoded)
                    XCTAssertEqual(restored.state(.zero), bottom)
                    XCTAssertEqual(restored.state(.init(x: 0, y: 1, z: 0)), top)
                }
            }
        }
    }

    func testTallPlantsKeepTheLowerSpeciesAndPreserveMissingContextExplicitly() throws {
        for species: UInt8 in 0..<6 {
            let value = try LegacySchematic.read(source([175, 175], metadata: [species, 8], size: SIMD3(1, 2, 1)))
            let bottom = try XCTUnwrap(value.state(.zero))
            let top = try XCTUnwrap(value.state(.init(x: 0, y: 1, z: 0)))
            XCTAssertEqual(bottom.name, try LegacySchematic.state(175, data: Int(species)).name)
            XCTAssertEqual(top.name, bottom.name)
            XCTAssertEqual(top.properties["half"], "upper")
            let restored = try LegacySchematic.read(LegacySchematic.root(value))
            XCTAssertEqual(restored.state(.zero), bottom)
            XCTAssertEqual(restored.state(.init(x: 0, y: 1, z: 0)), top)
        }
        for id: UInt8 in [64, 175] {
            for metadata: UInt8 in [0, 8] {
                let value = try LegacySchematic.read(source([id], metadata: [metadata], size: SIMD3(1, 1, 1)))
                XCTAssertEqual(value.palette.first?.name, LegacyBlockContext.unresolvedName)
                XCTAssertEqual(value.palette.first?.properties["id"], String(id))
                XCTAssertEqual(value.palette.first?.properties["data"], String(metadata))
                XCTAssertThrowsError(try LegacySchematic.root(value))
            }
        }
        let lower = try LegacySchematic.state(64, data: 0)
        let upper = try LegacySchematic.state(64, data: 8)
        let inconsistent = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 2, 1), palette: [lower, upper], indices: [0, 1], objects: [])
        XCTAssertThrowsError(try LegacySchematic.root(inconsistent))
    }

    private func source(_ blocks: [UInt8], metadata: [UInt8], size: SIMD3<Int>) -> NBT {
        .compound([
            "Materials": .string("Alpha"), "Width": .short(Int16(size.x)), "Height": .short(Int16(size.y)), "Length": .short(Int16(size.z)),
            "Blocks": .bytes(Data(blocks)), "Data": .bytes(Data(metadata)), "TileEntities": .list(type: 10, []), "Entities": .list(type: 10, []),
        ])
    }

    func testAliasesKeepCanonicalNumericIDsAndMetadataAcrossPaletteOrders() throws {
        let stairs = BlockState(name: "minecraft:oak_stairs", properties: ["facing": "east", "half": "bottom", "shape": "straight", "waterlogged": "false"])
        let log = BlockState(name: "minecraft:birch_log", properties: ["axis": "x"])
        XCTAssertEqual(try LegacySchematic.state(53, data: 15), stairs)
        XCTAssertEqual(try LegacySchematic.state(0, data: 15), .air)
        let states = [stairs, log, .air, stairs]
        for palette in [[stairs, .air, log], [log, stairs, .air]] {
            let indices = states.map { UInt32(palette.firstIndex(of: $0)!) }
            let value = BlockClipboard(dataVersion: 3955, size: SIMD3(4, 1, 1), palette: palette, indices: indices, objects: [])
            let root = try LegacySchematic.root(value)
            XCTAssertEqual(root["Blocks"], .bytes(Data([53, 17, 0, 53])))
            XCTAssertEqual(root["Data"], .bytes(Data([0, 6, 0, 0])))
            XCTAssertNil(root["AddBlocks"])
            let restored = try LegacySchematic.read(root)
            for x in 0..<4 { XCTAssertEqual(restored.state(.init(x: x, y: 0, z: 0)), states[x]) }
        }
    }
}
