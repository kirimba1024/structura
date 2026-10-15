import Foundation
import Formats
import WorldModel
import XCTest

final class LegacySchematicEncodingTests: XCTestCase {
    func testAliasesKeepCanonicalNumericIDsAndMetadataAcrossPaletteOrders() throws {
        let stairs = BlockState(name: "minecraft:oak_stairs",properties: ["facing":"east","half":"bottom","shape":"straight","waterlogged":"false"])
        let log = BlockState(name: "minecraft:birch_log",properties: ["axis":"x"])
        XCTAssertEqual(try LegacySchematic.state(53,data: 15),stairs)
        XCTAssertEqual(try LegacySchematic.state(0,data: 15),.air)
        let states = [stairs,log,.air,stairs]
        for palette in [[stairs,.air,log],[log,stairs,.air]] {
            let indices = states.map { UInt32(palette.firstIndex(of: $0)!) }
            let value = BlockClipboard(dataVersion: 3955,size: SIMD3(4,1,1),palette: palette,indices: indices,objects: [])
            let root = try LegacySchematic.root(value)
            XCTAssertEqual(root["Blocks"],.bytes(Data([53,17,0,53])))
            XCTAssertEqual(root["Data"],.bytes(Data([0,6,0,0])))
            XCTAssertNil(root["AddBlocks"])
            let restored = try LegacySchematic.read(root)
            for x in 0..<4 { XCTAssertEqual(restored.state(.init(x: x,y: 0,z: 0)),states[x]) }
        }
    }
}
