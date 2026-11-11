import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class StructureConversionLossTests: XCTestCase {
    private let value = BlockClipboard(
        dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
    private let foreign = NBT.compound(["empty": .list(type: 4, []), "exact": .long(9_007_199_254_740_993)])

    func testNativeSNBTConversionReportsTypedEmptyListsBeforeWriting() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("typed.nbt")
        let output = folder.appendingPathComponent("typed.snbt")
        let binary = folder.appendingPathComponent("copy.nbt")
        let root = try changing(StructureFormat.root(value, spongeVersion: nil), path: ["Foreign"], to: foreign)
        try StructureFormat.writeRoot(root, to: input)
        let sentinel = Data("keep destination".utf8)
        try sentinel.write(to: output)
        XCTAssertThrowsError(try StructureConversion.convert(input, to: output)) {
            XCTAssertTrue($0.localizedDescription.contains("empty NBT lists"))
        }
        XCTAssertEqual(try Data(contentsOf: output), sentinel)
        let result = try StructureConversion.convert(input, to: output, strict: false)
        XCTAssertEqual(result.warnings, ["SNBT does not retain the element types of empty NBT lists"])
        let text = try StructureFormat.decode(Data(contentsOf: output), format: .snbt)
        XCTAssertEqual(text["Foreign"]?["empty"], .list(type: 0, []))
        XCTAssertEqual(text["Foreign"]?["exact"], foreign["exact"])
        XCTAssertTrue(try StructureConversion.convert(input, to: binary).warnings.isEmpty)
        XCTAssertEqual(try StructureFormat.decode(Data(contentsOf: binary), format: .nbt), root)
    }

    func testEverySpongeVersionRefusesUnknownDocumentFieldsBeforeWritingAndNativeCopiesKeepThem() throws {
        for version in 1...3 {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let input = folder.appendingPathComponent("source.schem")
            let output = folder.appendingPathComponent("target.nbt")
            let copy = folder.appendingPathComponent("copy.schem")
            let root = try modifiedSponge(version, path: [], value: foreign)
            try StructureFormat.writeRoot(root, to: input)
            let original = try Data(contentsOf: input)
            let sentinel = Data("existing destination".utf8)
            try sentinel.write(to: output)
            XCTAssertThrowsError(try StructureConversion.convert(input, to: output, strict: true)) {
                XCTAssertTrue($0.localizedDescription.contains("Foreign"), $0.localizedDescription)
            }
            XCTAssertEqual(try Data(contentsOf: output), sentinel)
            let result = try StructureConversion.convert(input, to: output, strict: false)
            XCTAssertTrue(result.warnings.contains { $0.contains("Foreign") })
            XCTAssertEqual(try StructureFormat.read(output).indices, [0])
            XCTAssertTrue(try StructureConversion.convert(input, to: copy).warnings.isEmpty)
            XCTAssertEqual(try StructureFormat.decode(Data(contentsOf: copy), format: .nbt), root)
            XCTAssertEqual(try Data(contentsOf: input), original)
        }
    }

    func testSpongeWrapperPayloadAndEntityRecordLossesAreAllReportedButTransferredNBTIsKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.schem")
        let output = folder.appendingPathComponent("target.nbt")
        let position = NBT.list(type: 6, [.double(0.5), .double(0), .double(0.5)])
        let object: NBT = .compound([
            "Id": .string("minecraft:chest"), "Pos": .ints([0, 0, 0]), "Data": .compound(["Foreign": foreign]), "WrapperForeign": foreign,
        ])
        let entity: NBT = .compound(["Id": .string("minecraft:pig"), "Pos": position, "Data": .compound(["Foreign": foreign]), "WrapperForeign": foreign])
        var root = try modifiedSponge(3, path: ["Blocks"], value: foreign)
        root = try changing(root, path: ["Schematic", "Blocks", "BlockEntities"], to: .list(type: 10, [object]))
        root = try changing(root, path: ["Schematic", "Entities"], to: .list(type: 10, [entity]))
        root = try changing(root, path: ["OuterForeign"], to: foreign)
        try StructureFormat.writeRoot(root, to: input)
        XCTAssertThrowsError(try StructureConversion.convert(input, to: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let warnings = try StructureConversion.convert(input, to: output, strict: false).warnings.joined(separator: "\n")
        for path in ["OuterForeign", "Schematic.Blocks.Foreign", "Schematic.Blocks.BlockEntities[].WrapperForeign", "Schematic.Entities[].WrapperForeign"] {
            XCTAssertTrue(warnings.contains(path), warnings)
        }
        let decoded = try StructureFormat.read(output)
        XCTAssertEqual(decoded.objects.first?.data["Foreign"], foreign)
        XCTAssertEqual(decoded.entities?.first?["Foreign"], foreign)
    }

    func testCleanSpongeConversionsAndLegacyInlineEntityFieldsRemainLossless() throws {
        for version in 1...3 {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let input = folder.appendingPathComponent("source.schem")
            let output = folder.appendingPathComponent("target.nbt")
            var root = try StructureFormat.root(value, spongeVersion: version)
            root = try removingOffset(root, version: version)
            if version < 3 {
                let entity: NBT = .compound([
                    "Id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Foreign": foreign,
                ])
                root = try changing(root, path: ["Entities"], to: .list(type: 10, [entity]))
            }
            try StructureFormat.writeRoot(root, to: input)
            XCTAssertTrue(try StructureConversion.convert(input, to: output).warnings.isEmpty)
            if version < 3 { XCTAssertEqual(try StructureFormat.read(output).entities?.first?["Foreign"], foreign) }
        }
    }

    private func modifiedSponge(_ version: Int, path: [String], value extra: NBT) throws -> NBT {
        let root = try removingOffset(StructureFormat.root(value, spongeVersion: version), version: version)
        return try changing(root, path: (version == 3 ? ["Schematic"] : []) + path + ["Foreign"], to: extra)
    }

    private func removingOffset(_ root: NBT, version: Int) throws -> NBT {
        try changing(root, path: version == 3 ? ["Schematic", "Offset"] : ["Offset"], to: nil)
    }

    private func changing(_ node: NBT, path: [String], to value: NBT?) throws -> NBT {
        guard let key = path.first, case .compound(var fields) = node else { throw WorldError.invalid("Invalid test fixture") }
        if path.count == 1 { fields[key] = value } else { fields[key] = try changing(XCTUnwrap(fields[key]), path: Array(path.dropFirst()), to: value) }
        return .compound(fields)
    }
}
