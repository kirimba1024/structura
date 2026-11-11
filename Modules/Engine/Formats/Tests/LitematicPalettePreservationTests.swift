import Formats
import WorldModel
import XCTest

final class LitematicPalettePreservationTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])

    func testPackedIndicesAcrossWordBoundarySurviveReadUpdateAndMetadataCounting() throws {
        let names = ["air", "stone", "glass", "dirt", "oak_planks", "cobblestone"].map { "minecraft:" + $0 }
        for (words, crossing) in [([UInt64(0x3000_0000_0000_0001), 0xA], 4), ([UInt64(0xB000_0000_0000_0001), 0xA], 5)] {
            let original: NBT = .compound([
                "Version": .int(6), "MinecraftDataVersion": .int(3955), "Metadata": .compound(["Foreign": .long(17)]),
                "Regions": .compound([
                    "Selection": .compound([
                        "Position": .compound(["x": .int(0), "y": .int(0), "z": .int(0)]),
                        "Size": .compound(["x": .int(23), "y": .int(1), "z": .int(1)]),
                        "BlockStatePalette": .list(type: 10, names.map { .compound(["Name": .string($0)]) }),
                        "BlockStates": .longs(words),
                    ])
                ]),
            ])
            var expected = [String](repeating: names[0], count: 23)
            expected[0] = names[1]
            expected[20] = names[3]
            expected[21] = names[crossing]
            expected[22] = names[2]
            let value = try LitematicFormat.read(original)
            XCTAssertEqual(value.indices.map { value.palette[Int($0)].name }, expected)
            let updated = try LitematicFormat.updating(original, with: value)
            XCTAssertEqual(updated["Regions"]?["Selection"]?["BlockStates"], .longs(words))
            XCTAssertEqual(updated["Metadata"]?["TotalBlocks"], .long(4))
            XCTAssertEqual(updated["Metadata"]?["Foreign"], .long(17))
        }
    }

    private func region(marker: Int64, position: Int, size: Int) throws -> NBT {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [stone, .air], indices: [0, 1], objects: [])
        let root = try LitematicFormat.root(value)
        guard case .compound(var fields)? = root["Regions"]?["Selection"], var palette = fields["BlockStatePalette"]?.items,
            case .compound(var entry) = palette[1]
        else {
            throw WorldError.invalid("Missing fixture region")
        }
        entry["Foreign"] = .long(marker)
        entry["Empty"] = .list(type: 4, [])
        palette[1] = .compound(entry)
        fields["BlockStatePalette"] = .list(type: 10, palette)
        fields["Position"] = .compound(["x": .int(Int32(position)), "y": .int(0), "z": .int(0)])
        fields["Size"] = .compound(["x": .int(Int32(size)), "y": .int(1), "z": .int(1)])
        return .compound(fields)
    }

    func testEachRegionKeepsItsOwnPaletteMetadataIncludingNegativeSize() throws {
        let regions = ["Left": try region(marker: 101, position: 1, size: -2), "Right": try region(marker: 202, position: 2, size: 2)]
        let original: NBT = .compound(["Version": .int(6), "MinecraftDataVersion": .int(3955), "Regions": .compound(regions)])
        var value = try LitematicFormat.read(original)
        var palette = value.palette
        var indices = value.indices
        palette.append(BlockState(name: "minecraft:glass", properties: [:]))
        indices[1] = UInt32(palette.count - 1)
        value = BlockClipboard(dataVersion: value.dataVersion, size: value.size, palette: palette, indices: indices, objects: value.objects)
        let saved = try LitematicFormat.updating(original, with: value)
        for (name, marker) in [("Left", Int64(101)), ("Right", Int64(202))] {
            let entry = try XCTUnwrap(saved["Regions"]?[name]?["BlockStatePalette"]?.items.first { $0["Name"]?.text == stone.name })
            XCTAssertEqual(entry["Foreign"], .long(marker))
            XCTAssertEqual(entry["Empty"], .list(type: 4, []))
        }
        XCTAssertEqual(saved["Regions"]?["Left"]?["Size"]?["x"], .int(-2))
        XCTAssertEqual(try LitematicFormat.read(saved).state(.init(x: 1, y: 0, z: 0))?.name, "minecraft:glass")
    }
}
