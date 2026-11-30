import Formats
import WorldModel
import XCTest

final class LitematicLayoutTests: XCTestCase {
    func testOnlyCombinedExtentAndOverlapReturnTheParsedRegionChoices() throws {
        let original = try fixture()
        XCTAssertNoThrow(try LitematicFormat.read(original))
        for position in [0, 4_194_304] {
            let root = try NBTPath("Regions.Right.Position.x").replacing(in: original, with: .int(Int32(position)))
            XCTAssertThrowsError(try LitematicFormat.read(root)) { error in
                XCTAssertEqual((error as? LitematicFormat.RegionChoiceRequired)?.names, ["Left", "Right"])
            }
            XCTAssertEqual(try LitematicFormat.read(root, region: "Right").size, SIMD3(repeating: 2))
        }
        let damaged = try NBTPath("Regions.Right.BlockStates").replacing(in: original, with: .longs([]))
        XCTAssertThrowsError(try LitematicFormat.read(damaged)) { error in
            XCTAssertFalse(error is LitematicFormat.RegionChoiceRequired)
            XCTAssertTrue(error.localizedDescription.contains("packed length"))
        }
    }

    func testUndoRemovesOnlyGeneratedExtensionsAcrossGrowthAndInteriorGaps() throws {
        let original = try fixture()
        let layout = try LitematicLayout(original)
        let value = try LitematicFormat.read(original)
        for axis in 0..<3 {
            for direction in [-1, 1] {
                var low = SIMD3<Int>.zero
                var high = SIMD3<Int>.zero
                if direction < 0 { low[axis] = -2 } else { high[axis] = 2 }
                let grown = try expanded(value, low: low, high: high)
                let saved = try LitematicFormat.updating(original, with: grown, offset: low, layout: layout)
                XCTAssertGreaterThan(try LitematicFormat.regions(saved).count, 2)
                let undone = try LitematicFormat.updating(saved, with: value, layout: layout)
                try assertOriginalRegions(undone, original: original)
                XCTAssertEqual(try LitematicFormat.regions(undone).count, 2)
                let redone = try LitematicFormat.updating(undone, with: grown, offset: low, layout: layout)
                try assertOriginalRegions(redone, original: original)
                XCTAssertEqual(try LitematicFormat.read(redone).indices, grown.indices)
                XCTAssertThrowsError(try LitematicFormat.updating(saved, with: value))
            }
        }
        var indices = value.indices
        indices[4] = 0
        let changed = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: indices, objects: value.objects, entities: value.entities)
        let saved = try LitematicFormat.updating(original, with: changed, layout: layout)
        XCTAssertEqual(try LitematicFormat.regions(saved).count, 3)
        let undone = try LitematicFormat.updating(saved, with: value, layout: layout)
        try assertOriginalRegions(undone, original: original)
        XCTAssertEqual(try LitematicFormat.read(undone).indices, value.indices)
        XCTAssertEqual(try LitematicFormat.regions(undone).count, 2)
    }

    func testCurrentExtensionMetadataAndEntityOwnerSurviveRepeatedSaves() throws {
        let original = try fixture()
        let layout = try LitematicLayout(original)
        var value = try LitematicFormat.read(original)
        var indices = value.indices
        indices[4] = 0
        let root = entity(x: 4.5)
        value = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: indices, objects: value.objects, entities: [root])
        var saved = try LitematicFormat.updating(original, with: value, layout: layout)
        let added = try XCTUnwrap(LitematicFormat.regions(saved).first { $0.name != "Left" && $0.name != "Right" })
        guard case .compound(var fields) = added.root else { throw WorldError.invalid("Invalid fixture extension") }
        fields["ForeignExtension"] = .compound(["empty": .list(type: 4, []), "large": .long(9_007_199_254_740_993)])
        fields["PendingBlockTicks"] = .list(type: 10, [.compound(["x": .short(0), "Empty": .list(type: 4, [])])])
        saved = try NBTPath(components: [.key("Regions"), .key(added.name)]).replacing(in: saved, with: .compound(fields))
        for _ in 0..<3 {
            saved = try LitematicFormat.updating(saved, with: value, layout: layout)
            let after = try XCTUnwrap(saved["Regions"]?[added.name])
            XCTAssertEqual(after["ForeignExtension"], fields["ForeignExtension"])
            XCTAssertEqual(after["PendingBlockTicks"], fields["PendingBlockTicks"])
            XCTAssertEqual(after["Entities"]?.items, [entity(x: 0.5)])
            XCTAssertEqual(try LitematicFormat.read(saved).entities, [root])
        }
        XCTAssertThrowsError(try LitematicFormat.updating(saved, with: LitematicFormat.read(original), layout: layout))
        let reshaped = try expanded(value, low: SIMD3(-1, 0, 0), high: .zero)
        let unchanged = try LitematicFormat.updating(saved, with: reshaped, offset: SIMD3(-1, 0, 0), layout: layout)
        XCTAssertEqual(unchanged["Regions"]?[added.name]?["ForeignExtension"], fields["ForeignExtension"])
        XCTAssertEqual(unchanged["Regions"]?[added.name]?["Entities"], saved["Regions"]?[added.name]?["Entities"])
    }

    func testAnonymousOwnershipUsesCurrentFileInsteadOfTheOriginalLayout() throws {
        let original = try fixture()
        let layout = try LitematicLayout(original)
        let value = try LitematicFormat.read(original)
        let moved = entity(x: -0.5)
        var changed = value
        changed.entities = [moved]
        let saved = try LitematicFormat.updating(original, with: changed, layout: layout)
        let local = try EntityTree.translated([moved], by: SIMD3(-1, -1, -1), dataVersion: value.dataVersion)
        XCTAssertEqual(saved["Regions"]?["Left"]?["Entities"]?.items, local)
        let grown = try expanded(changed, low: SIMD3(-2, 0, 0), high: .zero)
        let again = try LitematicFormat.updating(saved, with: grown, offset: SIMD3(-2, 0, 0), layout: layout)
        XCTAssertEqual(again["Regions"]?["Left"]?["Entities"], saved["Regions"]?["Left"]?["Entities"])
        let undone = try LitematicFormat.updating(again, with: changed, layout: layout)
        XCTAssertEqual(undone["Regions"]?["Left"]?["Entities"], saved["Regions"]?["Left"]?["Entities"])
        XCTAssertEqual(try LitematicFormat.read(undone).entities, [moved])
    }

    func testNamedRegionKeepsNeighborsAndRejectsChangedScopeOrMissingOriginalRegions() throws {
        let original = try fixture()
        let layout = try LitematicLayout(original, region: "Left")
        let value = try LitematicFormat.read(original, region: "Left")
        let grown = try expanded(value, low: SIMD3(-2, -1, -1), high: SIMD3(1, 1, 1))
        let saved = try LitematicFormat.updating(original, with: grown, region: "Left", offset: SIMD3(-2, -1, -1), layout: layout)
        XCTAssertEqual(saved["Regions"]?["Right"], original["Regions"]?["Right"])
        let undone = try LitematicFormat.updating(saved, with: value, region: "Left", layout: layout)
        try assertOriginalRegions(undone, original: original)
        let resized = try LitematicFormat.updating(saved, with: value, region: "Left")
        XCTAssertTrue(try LitematicFormat.read(resized, region: "Left").hasSameBlocks(as: value))
        XCTAssertEqual(resized["Regions"]?["Right"], original["Regions"]?["Right"])
        XCTAssertThrowsError(try LitematicFormat.updating(original, with: value, region: "Right", layout: layout))
        let right = try XCTUnwrap(original["Regions"]?["Right"])
        let missing = try NBTPath("Regions").replacing(in: original, with: .compound(["Right": right]))
        XCTAssertThrowsError(try LitematicFormat.updating(missing, with: LitematicFormat.read(original), layout: LitematicLayout(original)))
        let tiny = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        let trimmed = try LitematicFormat.updating(original, with: tiny, region: "Left", layout: layout)
        XCTAssertTrue(try LitematicFormat.read(trimmed, region: "Left").hasSameBlocks(as: tiny))
        XCTAssertEqual(trimmed["Regions"]?["Right"], original["Regions"]?["Right"])
    }

    func testTickTranslationPreservesEmptyListTypesAndRefusesNumericTypeOverflow() throws {
        let original = try fixture()
        let value = try LitematicFormat.read(original, region: "Right")
        let grown = try expanded(value, low: SIMD3(-1, 0, 0), high: .zero)
        for coordinate in [NBT.byte(127), .short(32767), .float(16_777_216)] {
            guard case .compound(var region)? = original["Regions"]?["Right"] else { throw WorldError.invalid("Invalid tick fixture") }
            region["PendingBlockTicks"] = .list(type: 10, [.compound(["x": coordinate])])
            let root = try NBTPath("Regions.Right").replacing(in: original, with: .compound(region))
            XCTAssertThrowsError(try LitematicFormat.updating(root, with: grown, region: "Right", offset: SIMD3(-1, 0, 0)))
        }
        let saved = try LitematicFormat.updating(original, with: grown, region: "Left", offset: SIMD3(-1, 0, 0))
        XCTAssertEqual(saved["Regions"]?["Left"]?["PendingBlockTicks"], .list(type: 0, []))
        let undone = try LitematicFormat.updating(saved, with: value, region: "Left", layout: LitematicLayout(original, region: "Left"))
        XCTAssertEqual(undone["Regions"]?["Left"]?["PendingBlockTicks"], .list(type: 0, []))
    }

    func testRegionNamesKeepDistinctUTF8SpellingAcrossSavedGrowthAndUndo() throws {
        guard case .compound(var root) = try fixture() else { throw WorldError.invalid("Invalid Unicode fixture") }
        let composed = "\u{e9}"
        let decomposed = "e\u{301}"
        var regions = NBTCompound()
        regions[composed] = root["Regions"]?["Left"]
        regions[decomposed] = root["Regions"]?["Right"]
        root["Regions"] = .compound(regions)
        let original = NBT.compound(root)
        let layout = try LitematicLayout(original)
        let value = try LitematicFormat.read(original)
        let grown = try expanded(value, low: SIMD3(-2, 0, 0), high: .zero)
        let saved = try LitematicFormat.updating(original, with: grown, offset: SIMD3(-2, 0, 0), layout: layout)
        let undone = try LitematicFormat.updating(saved, with: value, layout: layout)
        XCTAssertEqual(try LitematicFormat.regions(undone).count, 2)
        for name in [composed, decomposed] {
            XCTAssertEqual(undone["Regions"]?[name]?["ForeignRegion"], original["Regions"]?[name]?["ForeignRegion"])
            XCTAssertEqual(undone["Regions"]?[name]?["Position"], original["Regions"]?[name]?["Position"])
        }
        let named = try LitematicLayout(original, region: composed)
        XCTAssertThrowsError(
            try LitematicFormat.updating(original, with: LitematicFormat.read(original, region: decomposed), region: decomposed, layout: named))
    }

    private func fixture() throws -> NBT {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 2), palette: [try BlockCatalog.resolve("stone")],
            indices: Array(repeating: 0, count: 8), objects: [])
        guard case .compound(var left)? = try LitematicFormat.root(value)["Regions"]?["Selection"] else {
            throw WorldError.invalid("Invalid fixture region")
        }
        var right = left
        left["Position"] = .compound(["x": .int(1), "y": .int(1), "z": .int(1)])
        left["Size"] = .compound(["x": .int(-2), "y": .int(-2), "z": .int(-2)])
        left["ForeignRegion"] = .list(type: 4, [])
        left["PendingBlockTicks"] = .list(type: 0, [])
        right["Position"] = .compound(["x": .int(8), "y": .int(0), "z": .int(0)])
        right["ForeignRegion"] = .long(9_007_199_254_740_993)
        return .compound([
            "Version": .int(6), "MinecraftDataVersion": .int(3955), "Regions": .compound(["Left": .compound(left), "Right": .compound(right)]),
            "Metadata": .compound(["Foreign": .list(type: 4, [])]), "ForeignRoot": .long(9_007_199_254_740_993),
        ])
    }

    private func expanded(_ value: BlockClipboard, low: SIMD3<Int>, high: SIMD3<Int>) throws -> BlockClipboard {
        let size = value.size &- low &+ high
        var palette = value.palette
        let air = palette.firstIndex(of: .air) ?? palette.count
        if air == palette.count { palette.append(.air) }
        var indices = [UInt32](repeating: UInt32(air), count: size.x * size.y * size.z)
        for y in 0..<value.size.y {
            for z in 0..<value.size.z {
                for x in 0..<value.size.x {
                    let p = SIMD3(x, y, z) &- low
                    indices[p.x + p.z * size.x + p.y * size.x * size.z] = value.indices[x + z * value.size.x + y * value.size.x * value.size.z]
                }
            }
        }
        return BlockClipboard(
            dataVersion: value.dataVersion, size: size, palette: palette, indices: indices,
            objects: try value.objects.map { try $0.translated(by: BlockPosition(x: -low.x, y: -low.y, z: -low.z), dataVersion: value.dataVersion) },
            entities: try EntityTree.translated(value.entities ?? [], by: -SIMD3<Double>(low), dataVersion: value.dataVersion))
    }

    private func assertOriginalRegions(_ saved: NBT, original: NBT) throws {
        for name in ["Left", "Right"] {
            let before = try XCTUnwrap(original["Regions"]?[name])
            let after = try XCTUnwrap(saved["Regions"]?[name])
            for key in ["Position", "Size", "ForeignRegion", "PendingBlockTicks", "TileEntities", "Entities"] { XCTAssertEqual(after[key], before[key]) }
            let initial = try LitematicFormat.read(original, region: name)
            let current = try LitematicFormat.read(saved, region: name)
            XCTAssertEqual(current.indices.map { current.palette[Int($0)] }, initial.indices.map { initial.palette[Int($0)] })
        }
        XCTAssertEqual(saved["ForeignRoot"], original["ForeignRoot"])
        XCTAssertEqual(saved["Metadata"]?["Foreign"], original["Metadata"]?["Foreign"])
    }

    private func entity(x: Double) -> NBT {
        .compound([
            "id": .string("minecraft:ocelot"), "Pos": .list(type: 6, [.double(x), .double(0.5), .double(0.5)]),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
    }
}
