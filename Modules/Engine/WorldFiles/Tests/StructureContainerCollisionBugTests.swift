import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class StructureContainerCollisionBugTests: XCTestCase {
    private let extras: [(String, NBT)] = [
        ("Version", .int(3)), ("Materials", .string("metadata")),
        ("Regions", .compound(["Author": .string("Unrelated regions")])),
        ("Schematic", .compound(["Version": .int(3), "Author": .string("Unrelated schematic")])),
        ("format_version", .int(1)),
    ]

    func testForeignHeadersSurviveOpenImportSaveAndNativeCopy() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        var variants = extras.map { ($0.0, [$0]) }
        variants.append(("combined", extras))
        for format in [StructureFileFormat.nbt, .snbt] {
            for (name, extra) in variants {
                var fields = try javaRoot()
                for (key, value) in extra { fields[key] = value }
                let input = directory.appendingPathComponent(name + "." + format.rawValue)
                try StructureFormat.writeRoot(.compound(fields), to: input)
                let bytes = try Data(contentsOf: input)
                let original = try StructureFormat.decode(bytes, format: format)
                let source = try StructureSource(file: input)
                try assertBarrel(source.clipboard)
                try assertBarrel(StructureFormat.read(input))
                XCTAssertTrue(source.openingIssues.isEmpty)
                try StructureFormat.validateSelection(source.root, region: nil, paletteIndex: 0)
                for (key, _) in extra { XCTAssertEqual(source.root[key], original[key]) }
                try emit(original, name: "\(name)-\(format.rawValue)-input")
                let saved = directory.appendingPathComponent(name + "-saved." + format.rawValue)
                try source.encoded(source.clipboard, to: saved).write(to: saved)
                let reopened = try StructureSource(file: saved)
                try assertBarrel(reopened.clipboard)
                XCTAssertEqual(reopened.root["Foreign"], source.root["Foreign"])
                for (key, _) in extra { XCTAssertEqual(reopened.root[key], original[key]) }
                try emit(StructureFormat.decode(Data(contentsOf: saved), format: format), name: "\(name)-\(format.rawValue)-save")
                let copy = directory.appendingPathComponent(name + "-copy." + format.rawValue)
                XCTAssertTrue(try StructureConversion.convert(input, to: copy).warnings.isEmpty)
                let copied = try StructureFormat.decode(Data(contentsOf: copy), format: format)
                XCTAssertEqual(copied, original)
                try assertBarrel(StructureSource(file: copy).clipboard)
                try emit(copied, name: "\(name)-\(format.rawValue)-copy")
                XCTAssertEqual(try Data(contentsOf: input), bytes)
            }
        }
    }

    func testForeignFieldsUseJavaLossRulesWhenChangingFormats() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        var fields = try javaRoot()
        for (key, extra) in extras { fields[key] = extra }
        let input = directory.appendingPathComponent("java.nbt")
        let output = directory.appendingPathComponent("converted.schem")
        try StructureFormat.writeRoot(.compound(fields), to: input)
        let sentinel = Data("keep destination".utf8)
        try sentinel.write(to: output)
        XCTAssertThrowsError(try StructureConversion.convert(input, to: output))
        XCTAssertEqual(try Data(contentsOf: output), sentinel)
        let result = try StructureConversion.convert(input, to: output, strict: false)
        for (key, _) in extras { XCTAssertTrue(result.warnings.contains { $0.contains(key) }, key) }
        XCTAssertFalse(result.warnings.contains { $0.contains("Legacy") || $0.contains("Sponge offset") || $0.contains("Litematic") })
        try assertBarrel(StructureFormat.read(output))
    }

    func testContradictingHeadersRefuseBeforePublishingOrChoosingAContainer() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        for (name, _, other) in try containers() where name != "java" {
            guard case .compound(let header) = other else { return XCTFail("Expected a compound header") }
            var fields = try javaRoot()
            for (key, value) in header { fields[key] = value }
            try assertRefused(.compound(fields), name: name, in: directory, ambiguous: true)
        }
        var brokenSponge = try javaRoot()
        brokenSponge["Version"] = .int(99)
        for key in ["Width", "Height", "Length"] { brokenSponge[key] = .short(1) }
        brokenSponge["Blocks"] = .string("corrupt payload")
        try assertRefused(.compound(brokenSponge), name: "corrupt-sponge-and-java", in: directory, ambiguous: true)
    }

    func testNativeHeadersRemainReadableAndCorruptPayloadsCannotFallBack() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        for (name, format, root) in try containers() {
            let input = directory.appendingPathComponent(name + "." + format.rawValue)
            try StructureFormat.writeRoot(root, to: input)
            let source = try StructureSource(file: input)
            XCTAssertEqual(source.clipboard.state(.zero)?.name, "minecraft:stone", name)
            let saved = directory.appendingPathComponent(name + "-saved." + format.rawValue)
            try source.encoded(source.clipboard, to: saved).write(to: saved)
            XCTAssertEqual(try StructureSource(file: saved).clipboard.state(.zero)?.name, "minecraft:stone", name)
            guard case .compound(var fields) = root else { return XCTFail("Expected a compound root") }
            switch name {
            case "java": fields["palette"] = .string("invalid")
            case "alpha": fields["Data"] = .string("invalid")
            case "litematic": fields["Regions"] = .string("invalid")
            case "bedrock": fields["structure"] = .string("invalid")
            case "wrapped-sponge":
                guard case .compound(var inner)? = fields["Schematic"] else { return XCTFail("Expected a Sponge wrapper") }
                inner["Blocks"] = .string("invalid")
                fields["Schematic"] = .compound(inner)
            default:
                fields[name == "sponge-3" ? "Blocks" : "BlockData"] = .string("invalid")
            }
            try assertRefused(.compound(fields), name: "invalid-" + name, in: directory, ambiguous: false, format: format)
        }
    }

    func testAlphaVersionMetadataAndSpongeSchematicMetadataDoNotCreateOtherContainers() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        for (name, format, value) in try containers() where ["alpha", "sponge-2"].contains(name) {
            guard case .compound(var fields) = value else { return XCTFail("Expected a compound root") }
            if name == "alpha" {
                fields["Version"] = .int(3)
            } else {
                fields["Schematic"] = .compound(["Version": .int(3), "Author": .string("metadata")])
            }
            let input = directory.appendingPathComponent("extra-" + name + "." + format.rawValue)
            try StructureFormat.writeRoot(.compound(fields), to: input)
            let source = try StructureSource(file: input)
            let saved = directory.appendingPathComponent("saved-" + name + "." + format.rawValue)
            try source.encoded(source.clipboard, to: saved).write(to: saved)
            let restored = try StructureSource(file: saved)
            XCTAssertEqual(restored.root["Version"], source.root["Version"])
            XCTAssertEqual(restored.root["Schematic"], source.root["Schematic"])
            XCTAssertEqual(restored.clipboard.state(.zero)?.name, "minecraft:stone")
        }
    }

    private func assertRefused(_ root: NBT, name: String, in directory: URL, ambiguous: Bool, format: StructureFileFormat = .nbt) throws {
        let input = directory.appendingPathComponent(name + "." + format.rawValue)
        let output = directory.appendingPathComponent(name + "-destination." + format.rawValue)
        let missing = directory.appendingPathComponent(name + "-new." + format.rawValue)
        let encoded =
            try format == .mcstructure
            ? NBTWriter.encode(root, littleEndian: true) : StructureFormat.encodedRoot(root, format: format == .schematic ? .nbt : format)
        try encoded.write(to: input)
        let bytes = try Data(contentsOf: input)
        let sentinel = Data("keep destination".utf8)
        try sentinel.write(to: output)
        XCTAssertThrowsError(try StructureSource(file: input)) {
            if ambiguous { XCTAssertTrue($0.localizedDescription.contains("Ambiguous structure container"), $0.localizedDescription) }
        }
        for strict in [false, true] {
            XCTAssertThrowsError(try StructureConversion.convert(input, to: output, strict: strict))
            XCTAssertEqual(try Data(contentsOf: output), sentinel)
            XCTAssertThrowsError(try StructureConversion.convert(input, to: missing, strict: strict))
            XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        }
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    private func containers() throws -> [(String, StructureFileFormat, NBT)] {
        let stone = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        var result: [(String, StructureFileFormat, NBT)] = [
            ("java", .nbt, try StructureFormat.root(stone, spongeVersion: nil)),
            ("alpha", .schematic, try LegacySchematic.root(stone)),
            ("litematic", .litematic, try LitematicFormat.root(stone)),
            ("bedrock", .mcstructure, try BedrockDocument.root(stone)),
            ("wrapped-sponge", .schem, try StructureFormat.root(stone, spongeVersion: 3)),
        ]
        for version in 1...3 {
            let root = try StructureFormat.root(stone, spongeVersion: version)
            result.append(("sponge-\(version)", .schem, version == 3 ? root["Schematic"] ?? root : root))
        }
        return result
    }

    private func assertBarrel(_ value: BlockClipboard) throws {
        XCTAssertEqual(value.size, SIMD3(repeating: 1))
        XCTAssertEqual(value.state(.zero)?.name, "minecraft:barrel")
        let item = try XCTUnwrap(value.objects.first?.data["Items"]?.items.first)
        XCTAssertEqual(item["id"], .string("minecraft:diamond"))
        XCTAssertEqual(item["count"], .int(64))
    }

    private func javaRoot() throws -> NBTCompound {
        let barrel = BlockState(name: "minecraft:barrel", properties: [:])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [barrel], indices: [0],
            objects: [
                BlockEntity(
                    position: .zero,
                    data: .compound([
                        "id": .string("minecraft:barrel"),
                        "Items": .list(type: 10, [.compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(64)])]),
                    ]))
            ])
        guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil) else { throw WorldError.invalid("Expected a Java fixture") }
        fields["Foreign"] = .compound(["Number": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])])
        return fields
    }

    private func emit(_ root: NBT, name: String) throws {
        if let output = ProcessInfo.processInfo.environment["STRUCTURA_CONTAINER_PROBE"] {
            try NBTWriter.encode(root).write(to: URL(fileURLWithPath: output).appendingPathComponent(name + ".nbt"))
        }
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
