import Formats
import WorldModel
import XCTest

final class LitematicPalettePreservationTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone",properties: [:])

    private func region(marker: Int64,position: Int,size: Int) throws -> NBT {
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,1),palette: [stone,.air],indices: [0,1],objects: [])
        let root = try LitematicFormat.root(value)
        guard case .compound(var fields)? = root["Regions"]?["Selection"],var palette = fields["BlockStatePalette"]?.items,case .compound(var entry) = palette[1] else {
            throw WorldError.invalid("Missing fixture region")
        }
        entry["Foreign"] = .long(marker); entry["Empty"] = .list(type: 4,[])
        palette[1] = .compound(entry); fields["BlockStatePalette"] = .list(type: 10,palette)
        fields["Position"] = .compound(["x":.int(Int32(position)),"y":.int(0),"z":.int(0)])
        fields["Size"] = .compound(["x":.int(Int32(size)),"y":.int(1),"z":.int(1)])
        return .compound(fields)
    }

    func testEachRegionKeepsItsOwnPaletteMetadataIncludingNegativeSize() throws {
        let regions = ["Left":try region(marker: 101,position: 1,size: -2),"Right":try region(marker: 202,position: 2,size: 2)]
        let original: NBT = .compound(["Version":.int(6),"MinecraftDataVersion":.int(3955),"Regions":.compound(regions)])
        var value = try LitematicFormat.read(original)
        var palette = value.palette,indices = value.indices
        palette.append(BlockState(name: "minecraft:glass",properties: [:])); indices[1] = UInt32(palette.count-1)
        value = BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: palette,indices: indices,objects: value.objects)
        let saved = try LitematicFormat.updating(original,with: value)
        for (name,marker) in [("Left",Int64(101)),("Right",Int64(202))] {
            let entry = try XCTUnwrap(saved["Regions"]?[name]?["BlockStatePalette"]?.items.first { $0["Name"]?.text == stone.name })
            XCTAssertEqual(entry["Foreign"],.long(marker))
            XCTAssertEqual(entry["Empty"],.list(type: 4,[]))
        }
        XCTAssertEqual(saved["Regions"]?["Left"]?["Size"]?["x"],.int(-2))
        XCTAssertEqual(try LitematicFormat.read(saved).state(.init(x: 1,y: 0,z: 0))?.name,"minecraft:glass")
    }
}
