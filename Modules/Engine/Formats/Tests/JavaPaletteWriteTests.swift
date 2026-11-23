import Formats
import WorldModel
import XCTest

final class JavaPaletteWriteTests: XCTestCase {
    private let glass = BlockState(name: "minecraft:glass", properties: [:])

    func testSplittingTuplesKeepsTheExactEntryOfEveryUnselectedCell() throws {
        let palettes = try ["stone", "dirt", "gold_block"].enumerated().map { variant, name in
            try (0..<2).map { try entry(name, marker: Int64(variant * 10 + $0)) }
        }
        let original = try root(palettes: palettes, indices: [0, 1, 0])
        for selected in palettes.indices {
            let value = try StructureFormat.read(original, paletteIndex: selected)
            var indices = value.indices
            indices[0] = UInt32(value.palette.count)
            indices[1] = UInt32(value.palette.count)
            let changed = BlockClipboard(
                dataVersion: value.dataVersion, size: value.size, palette: value.palette + [glass], indices: indices, objects: [])
            let saved = try update(original, value: changed, selected: selected)
            for variant in palettes.indices {
                let reopened = try StructureFormat.read(saved, paletteIndex: variant)
                for x in 0..<3 {
                    let expected = variant == selected && x < 2 ? glass : try StructureFormat.state(palettes[variant][x == 1 ? 1 : 0])
                    XCTAssertEqual(reopened.state(.init(x: x, y: 0, z: 0)), expected)
                    if variant != selected || x == 2 {
                        XCTAssertEqual(try cellEntry(saved, at: x, variant: variant), palettes[variant][x == 1 ? 1 : 0])
                    }
                }
            }
            let restored = try update(saved, value: value, selected: selected)
            for variant in palettes.indices {
                for x in 0..<3 { XCTAssertEqual(try cellEntry(restored, at: x, variant: variant), palettes[variant][x == 1 ? 1 : 0]) }
            }
        }
    }

    func testUnchangedAmbiguousSelectedEntriesKeepTheirOriginalReferences() throws {
        let palettes = [[try entry("stone", marker: 1), try entry("stone", marker: 2)], [try entry("dirt", marker: 3), try entry("dirt", marker: 4)]]
        let original = try root(palettes: palettes, indices: [0, 1])
        for selected in palettes.indices {
            let value = try StructureFormat.read(original, paletteIndex: selected)
            let saved = try update(original, value: value, selected: selected)
            XCTAssertEqual(saved["palettes"], original["palettes"])
            XCTAssertEqual(saved["blocks"], original["blocks"])
        }
    }

    func testNewMaterialUsesUniqueNativeMetadataAndRefusesAnAmbiguousChoice() throws {
        for ambiguous in [false, true] {
            let selected = [try entry("stone", marker: 1), try entry("glass", marker: 2), try entry("glass", marker: ambiguous ? 3 : 2)]
            let other = [try entry("dirt", marker: 4), try entry("dirt", marker: 5), try entry("dirt", marker: 6)]
            let original = try root(palettes: [selected, other], indices: [0])
            let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [glass], indices: [0], objects: [])
            if ambiguous {
                XCTAssertThrowsError(try update(original, value: value, selected: 0)) { XCTAssertTrue($0.localizedDescription.contains("ambiguous")) }
            } else {
                let saved = try update(original, value: value, selected: 0)
                XCTAssertEqual(try cellEntry(saved, at: 0, variant: 0), selected[1])
                XCTAssertEqual(try cellEntry(saved, at: 0, variant: 1), other[0])
            }
        }
    }

    func testSharedNBTKeepsItsNativeMissingIDAndTypedCoordinates() throws {
        let barrel = try BlockCatalog.resolve("barrel")
        let chest = try BlockCatalog.resolve("chest")
        let originalNBT: NBT = .compound([
            "x": .long(0), "y": .short(0), "z": .byte(0), "Foreign": .long(9_007_199_254_740_993), "Items": .list(type: 10, []),
        ])
        let original = try root(
            palettes: [[barrel.nbt], [chest.nbt]], indices: [0], objects: [BlockEntity(position: .zero, data: originalNBT)])
        for selected in 0..<2 {
            let value = try StructureFormat.read(original, paletteIndex: selected)
            let saved = try update(original, value: value, selected: selected)
            XCTAssertEqual(saved["blocks"]?.items.first?["nbt"], original["blocks"]?.items.first?["nbt"])
            XCTAssertNil(saved["blocks"]?.items.first?["nbt"]?["id"])
            for variant in 0..<2 {
                XCTAssertEqual(
                    try StructureFormat.read(saved, paletteIndex: variant).objects, try StructureFormat.read(original, paletteIndex: variant).objects)
            }
            let state = selected == 0 ? chest : barrel
            let object = BlockEntity(position: .zero, data: BlockEntityType.completing(originalNBT, for: state)).moved(to: .zero)
            let changed = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [state], indices: [0], objects: [object])
            let replaced = try update(original, value: changed, selected: selected)
            XCTAssertEqual(try StructureFormat.read(replaced, paletteIndex: selected).objects, [object])
            XCTAssertEqual(
                try StructureFormat.read(replaced, paletteIndex: 1 - selected).objects, try StructureFormat.read(original, paletteIndex: 1 - selected).objects)
            XCTAssertEqual(replaced["blocks"]?.items.first?["nbt"], original["blocks"]?.items.first?["nbt"])
        }
    }

    func testAddingAndRemovingInternalSharedCellsRefusesButOneVariantCanChangeCoverage() throws {
        for count in [1, 2] {
            let original = try root(palettes: Array(repeating: [try entry("stone", marker: 1)], count: count), indices: [0, BlockClipboard.omitted])
            for indices in [[UInt32(0), 0], [BlockClipboard.omitted, BlockClipboard.omitted]] {
                let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [glass], indices: indices, objects: [])
                if count == 1 {
                    let saved = try update(original, value: value, selected: 0)
                    XCTAssertEqual(
                        try StructureFormat.read(saved).indices.filter { $0 != BlockClipboard.omitted }.count,
                        indices.filter { $0 != BlockClipboard.omitted }.count)
                } else {
                    XCTAssertThrowsError(try update(original, value: value, selected: 0)) { XCTAssertTrue($0.localizedDescription.contains("another palette")) }
                }
            }
        }
    }

    private func entry(_ name: String, marker: Int64) throws -> NBT {
        guard case .compound(var fields) = try BlockCatalog.resolve(name).nbt else { throw WorldError.invalid("Missing fixture entry") }
        fields["Foreign"] = .long(9_007_199_254_740_993 + marker)
        fields["Empty"] = .list(type: 4, [])
        return .compound(fields)
    }

    private func root(palettes: [[NBT]], indices: [UInt32], objects: [BlockEntity] = []) throws -> NBT {
        let blocks: [NBT] = indices.enumerated().compactMap { x, state in
            guard state != BlockClipboard.omitted else { return nil }
            var fields: [String: NBT] = ["pos": .list(type: 3, [.int(Int32(x)), .int(0), .int(0)]), "state": .int(Int32(state))]
            fields["nbt"] = objects.first { $0.position == BlockPosition(x: x, y: 0, z: 0) }?.data
            return .compound(fields)
        }
        return .compound([
            "DataVersion": .int(3955), "size": .list(type: 3, [.int(Int32(indices.count)), .int(1), .int(1)]),
            "palettes": .list(type: 9, palettes.map { .list(type: 10, $0) }), "blocks": .list(type: 10, blocks), "entities": .list(type: 10, []),
        ])
    }

    private func update(_ original: NBT, value: BlockClipboard, selected: Int) throws -> NBT {
        let records = Dictionary(
            uniqueKeysWithValues: (original["blocks"]?.items ?? []).map { ($0["pos"]!.items.map { String($0.integer!) }.joined(separator: ","), $0) })
        return try JavaPaletteWrite.preservingVariants(
            StructureFormat.root(value, spongeVersion: nil), original: original, originalBlocks: records, paletteIndex: selected)
    }

    private func cellEntry(_ root: NBT, at x: Int, variant: Int) throws -> NBT {
        let block = try XCTUnwrap(root["blocks"]?.items.first { $0["pos"]?.items.first?.integer == x })
        let index = try XCTUnwrap(block["state"]?.integer)
        return try XCTUnwrap(root["palettes"]?.items[variant].items[index])
    }
}
