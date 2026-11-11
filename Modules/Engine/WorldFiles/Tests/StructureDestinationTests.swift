import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class StructureDestinationTests: XCTestCase {
    func testEmptyBlockListTypesSurviveNativeCopiesAndStrictTextRefusesOnlyActualLoss() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for tag: UInt8 in 0...12 {
            let root: NBT = .compound([
                "DataVersion": .int(3955), "size": .list(type: 3, [.int(1), .int(1), .int(1)]),
                "palette": .list(type: 10, [.compound(["Name": .string("minecraft:air")])]),
                "blocks": .list(type: tag, []), "Foreign": .long(9_007_199_254_740_993),
            ])
            let input = folder.appendingPathComponent("source-\(tag).nbt")
            let native = folder.appendingPathComponent("converted-\(tag).nbt")
            let exported = folder.appendingPathComponent("exported-\(tag).nbt")
            let text = folder.appendingPathComponent("converted-\(tag).snbt")
            try StructureFormat.writeRoot(root, to: input)
            let original = try Data(contentsOf: input)
            XCTAssertTrue(try StructureConversion.convert(input, to: native).warnings.isEmpty)
            XCTAssertEqual(try StructureFormat.decode(Data(contentsOf: native), text: false), root)
            let source = try StructureSource(file: input)
            try source.export(source.clipboard, to: exported)
            let saved = try StructureFormat.decode(Data(contentsOf: exported), text: false)
            XCTAssertEqual(saved["blocks"], root["blocks"])
            XCTAssertEqual(saved["Foreign"], root["Foreign"])
            if tag == 0 {
                XCTAssertTrue(try StructureConversion.convert(input, to: text).warnings.isEmpty)
            } else {
                let sentinel = Data("Keep existing output".utf8)
                try sentinel.write(to: text)
                XCTAssertThrowsError(try StructureConversion.convert(input, to: text)) {
                    XCTAssertTrue($0.localizedDescription.contains("empty NBT lists"))
                }
                XCTAssertEqual(try Data(contentsOf: text), sentinel)
                XCTAssertEqual(
                    try StructureConversion.convert(input, to: text, strict: false).warnings,
                    ["SNBT does not retain the element types of empty NBT lists"])
            }
            XCTAssertEqual(try Data(contentsOf: input), original)
        }
    }

    func testEachContainerAcceptsOnlyItsOwnExtensionAndExistingTextRoute() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        for format in StructureFormat.extensions {
            let input = root.appendingPathComponent("input." + format)
            try StructureFormat.write(value, to: input)
            let source = try StructureSource(file: input)
            let original = try Data(contentsOf: input)
            let allowed: Set<String> = ["nbt", "snbt"].contains(format) ? ["nbt", "snbt"] : format == "schem" ? ["schem", "snbt"] : [format]
            for destination in StructureFormat.extensions + ["json"] {
                let output = root.appendingPathComponent(format + "-copy." + destination)
                if allowed.contains(destination) {
                    try source.export(source.clipboard, to: output, publication: .create)
                    XCTAssertEqual(try StructureFormat.read(output).state(.zero)?.name, "minecraft:stone", format + " → " + destination)
                } else {
                    XCTAssertThrowsError(try source.export(source.clipboard, to: output, publication: .create), format + " → " + destination)
                    XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                }
            }
            XCTAssertEqual(try Data(contentsOf: input), original)
        }
    }

    func testNativeAndTextPreserveForeignFieldsWhileExplicitConvertCreatesRealLitematic() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil) else { return XCTFail("Expected native root") }
        fields["Foreign"] = .long(9_007_199_254_740_993)
        fields["Short"] = .short(300)
        let input = root.appendingPathComponent("source.nbt")
        try StructureFormat.writeRoot(.compound(fields), to: input)
        let source = try StructureSource(file: input)
        for format in ["nbt", "snbt"] {
            let output = root.appendingPathComponent("same." + format)
            try source.export(source.clipboard, to: output, publication: .create)
            let saved = try StructureSource(file: output)
            XCTAssertEqual(saved.root["Foreign"], fields["Foreign"])
            XCTAssertEqual(saved.root["Short"], fields["Short"])
        }
        let plain = root.appendingPathComponent("plain.nbt")
        try StructureFormat.write(value, to: plain)
        let output = root.appendingPathComponent("converted.litematic")
        _ = try StructureConversion.convert(plain, to: output, publication: .create)
        let saved = try StructureSource(file: output)
        XCTAssertNotNil(saved.root["Regions"])
        XCTAssertEqual(saved.clipboard.state(.zero)?.name, "minecraft:stone")
    }

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
