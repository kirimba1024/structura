import Formats
import Foundation
import WorldModel
import XCTest

final class SpongeEntityPreservationTests: XCTestCase {
    func testSpongeThreeKeepsEveryForeignIdTagType() throws {
        let values: [NBT] = [
            .byte(-1), .short(-2), .int(-3), .long(9_007_199_254_740_993), .float(1.25), .double(-2.5),
            .string("mod:foreign"), .bytes(Data([0, 255])), .ints([Int32.min, Int32.max]), .longs([0, UInt64.max]),
            .list(type: 4, []), .compound(["Id": .long(42), "Empty": .list(type: 11, [])]),
        ]
        for value in values {
            let data: NBT = .compound(["Id": value, "Health": .float(13)])
            let position: NBT = .list(type: 6, [.double(0.125), .double(0.5), .double(0.875)])
            let root: NBT = .compound([
                "Schematic": .compound([
                    "Version": .int(3), "DataVersion": .int(3955), "Width": .short(1), "Height": .short(1), "Length": .short(1),
                    "Blocks": .compound(["Palette": .compound(["minecraft:air": .int(0)]), "Data": .bytes(Data([0]))]),
                    "Entities": .list(type: 10, [.compound(["Id": .string("minecraft:pig"), "Pos": position, "Data": data])]),
                ])
            ])
            let result = try StructureFormat.read(root)
            XCTAssertEqual(result.entities, [.compound(["id": .string("minecraft:pig"), "Pos": position, "Id": value, "Health": .float(13)])])
        }
    }

    func testSpongeThreeFileRoundTripKeepsTypedFieldsAndPassengers() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".schem")
        defer { try? FileManager.default.removeItem(at: file) }
        let original = clipboard(foreignId: .compound(["Value": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]))
        try StructureFormat.write(original, to: file)
        let restored = try StructureFormat.read(file)
        XCTAssertEqual(restored.entities, original.entities)
        XCTAssertEqual(restored.indices, original.indices)
        XCTAssertEqual(restored.palette, original.palette)
    }

    func testOlderSpongeVersionsRemoveTheServiceIdAndKeepNestedForeignFields() throws {
        let original = clipboard(foreignId: nil)
        for version in [1, 2] {
            let root = try StructureFormat.root(original, spongeVersion: version)
            let restored = try StructureFormat.read(root)
            XCTAssertEqual(restored.entities, original.entities)
            XCTAssertNil(restored.entities?.first?["Id"])
        }
    }

    private func clipboard(foreignId: NBT?) -> BlockClipboard {
        let passenger: NBT = .compound([
            "id": .string("minecraft:chicken"), "UUID": .ints([5, 6, 7, 8]),
            "Pos": .list(type: 6, [.double(0.5), .double(1.25), .double(0.5)]), "Id": .bytes(Data([0, 255])),
        ])
        var fields: [String: NBT] = [
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0.25), .double(0.5)]), "Health": .float(13),
            "Custom": .compound(["Id": .longs([0, UInt64.max]), "Empty": .list(type: 11, [])]),
            "Passengers": .list(type: 10, [passenger]),
        ]
        fields["Id"] = foreignId
        return BlockClipboard(dataVersion: 3955, size: SIMD3(1, 2, 1), palette: [.air], indices: [0, 0], objects: [], entities: [.compound(fields)])
    }
}
