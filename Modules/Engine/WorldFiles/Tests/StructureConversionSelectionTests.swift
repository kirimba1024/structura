import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class StructureConversionSelectionTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])
    private let foreign: NBT = .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])])

    func testNativeJavaCopyWithoutASelectorKeepsEveryPaletteAndTypedField() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var fields = try javaRoot()
        fields["Foreign"] = foreign
        let root = NBT.compound(fields)
        let input = folder.appendingPathComponent("source.nbt")
        let output = folder.appendingPathComponent("copy.nbt")
        try StructureFormat.writeRoot(root, to: input)
        let original = try Data(contentsOf: input)
        XCTAssertEqual(try StructureConversion.convert(input, to: output).warnings, [])
        XCTAssertEqual(try StructureFormat.decode(Data(contentsOf: output), format: .nbt), root)
        XCTAssertEqual(try StructureFormat.read(root, paletteIndex: 0).state(.zero), stone)
        XCTAssertEqual(try StructureFormat.read(root, paletteIndex: 1).state(.zero), glass)
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    func testExplicitZeroAndOneHaveTheSameStrictAndLossRules() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        try StructureFormat.writeRoot(.compound(try javaRoot()), to: input)
        let original = try Data(contentsOf: input)
        let sentinel = Data("keep destination".utf8)
        for format in ["nbt", "snbt"] {
            for palette in 0...1 {
                let output = folder.appendingPathComponent("selected-\(palette)." + format)
                try sentinel.write(to: output)
                XCTAssertThrowsError(try StructureConversion.convert(input, to: output, paletteIndex: palette)) {
                    XCTAssertTrue($0.localizedDescription.contains("Only alternate palette \(palette) is exported"), $0.localizedDescription)
                }
                XCTAssertEqual(try Data(contentsOf: output), sentinel)
                let result = try StructureConversion.convert(input, to: output, strict: false, paletteIndex: palette)
                XCTAssertTrue(result.warnings.contains("Only alternate palette \(palette) is exported"))
                let root = try StructureFormat.decode(Data(contentsOf: output), format: format == "nbt" ? .nbt : .snbt)
                XCTAssertNil(root["palettes"])
                XCTAssertEqual(try StructureFormat.read(root).state(.zero), palette == 0 ? stone : glass)
                XCTAssertEqual(try Data(contentsOf: input), original)
            }
        }
    }

    func testSingleJavaPaletteAcceptsExplicitZeroAndRejectsOtherIndicesBeforeReplacingOutput() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        let output = folder.appendingPathComponent("copy.nbt")
        var root = try javaRoot()
        root["palettes"] = nil
        root["palette"] = .list(type: 10, [stone.nbt])
        try StructureFormat.writeRoot(.compound(root), to: input)
        XCTAssertEqual(try StructureConversion.convert(input, to: output, paletteIndex: 0).warnings, [])
        let before = try Data(contentsOf: output)
        for index in [-1, 1, Int.max] {
            XCTAssertThrowsError(try StructureConversion.convert(input, to: output, strict: false, paletteIndex: index)) {
                XCTAssertTrue($0.localizedDescription.contains("palette index"), $0.localizedDescription)
            }
            XCTAssertEqual(try Data(contentsOf: output), before)
        }
    }

    func testNativeLitematicValidatesTheContentOfEveryRegionBeforePublishing() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let corruptions: [(String, String, NBT?)] = [
            ("missing", "BlockStates", nil),
            ("wrong-type", "BlockStates", .ints([0])),
            ("short", "BlockStates", .longs([])),
            ("long", "BlockStates", .longs([0, 0])),
            ("index", "BlockStates", .longs([3])),
            ("empty-palette", "BlockStatePalette", .list(type: 10, [])),
            ("wrong-palette", "BlockStatePalette", .list(type: 8, [.string("minecraft:stone")])),
            ("tile", "TileEntities", .list(type: 10, [.compound(["x": .int(9), "y": .int(0), "z": .int(0)])])),
            ("entity", "Entities", .string("invalid entity list")),
        ]
        let input = folder.appendingPathComponent("source.litematic")
        let missing = folder.appendingPathComponent("new.litematic")
        let existing = folder.appendingPathComponent("existing.litematic")
        let sentinel = Data("existing file".utf8)
        try sentinel.write(to: existing)
        for (name, key, value) in corruptions {
            var invalid = region(position: 4)
            invalid[key] = value
            let root = litematic(["A": .compound(region(position: 0)), "B": .compound(invalid)])
            try StructureFormat.writeRoot(root, to: input)
            let original = try Data(contentsOf: input)
            for strict in [true, false] {
                XCTAssertThrowsError(try StructureConversion.convert(input, to: missing, strict: strict), name)
                XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path), name)
                XCTAssertThrowsError(try StructureConversion.convert(input, to: existing, strict: strict), name)
                XCTAssertEqual(try Data(contentsOf: existing), sentinel, name)
            }
            XCTAssertEqual(try Data(contentsOf: input), original, name)
        }
    }

    func testNativeLitematicCopyKeepsOverlappingAndDistantNamedRegionsWithoutMergingTheirVolume() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for version in 5...7 {
            for position in [0, 10_000_000] {
                var first = region(position: 0)
                first["Foreign"] = foreign
                first["PendingBlockTicks"] = .list(type: 10, [.compound(["Foreign": foreign])])
                first["Size"] = .compound(["x": .int(-2), "y": .int(1), "z": .int(1)])
                var second = first
                second["Position"] = .compound(["x": .int(Int32(position)), "y": .int(0), "z": .int(0)])
                let root = litematic(["A": .compound(first), "B": .compound(second)], version: version)
                let input = folder.appendingPathComponent("source-\(version)-\(position).litematic")
                let output = folder.appendingPathComponent("copy-\(version)-\(position).litematic")
                try StructureFormat.writeRoot(root, to: input)
                let original = try Data(contentsOf: input)
                XCTAssertEqual(try StructureConversion.convert(input, to: output).warnings, [])
                let saved = try StructureFormat.decode(Data(contentsOf: output), format: .litematic)
                XCTAssertEqual(saved, root)
                XCTAssertThrowsError(try LitematicFormat.read(saved))
                for name in ["A", "B"] {
                    let selected = try LitematicFormat.read(saved, region: name)
                    XCTAssertEqual(selected.size, SIMD3(2, 1, 1))
                    XCTAssertEqual(selected.state(.zero), stone)
                }
                XCTAssertEqual(try Data(contentsOf: input), original)
            }
        }
    }

    private func javaRoot() throws -> NBTCompound {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        guard case .compound(var root) = try StructureFormat.root(value, spongeVersion: nil) else { throw WorldError.invalid("Missing fixture root") }
        root["palette"] = nil
        root["palettes"] = .list(type: 9, [stone, glass].map { .list(type: 10, [$0.nbt]) })
        return root
    }

    private func region(position: Int) -> [String: NBT] {
        [
            "Position": .compound(["x": .int(Int32(position)), "y": .int(0), "z": .int(0)]),
            "Size": .compound(["x": .int(1), "y": .int(1), "z": .int(1)]),
            "BlockStatePalette": .list(type: 10, [stone.nbt]), "BlockStates": .longs([0]),
        ]
    }

    private func litematic(_ regions: [String: NBT], version: Int = 6) -> NBT {
        .compound([
            "Version": .int(Int32(version)), "MinecraftDataVersion": .int(3955), "Regions": .compound(regions), "Foreign": foreign,
        ])
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
