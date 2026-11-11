import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class StructureDestinationTests: XCTestCase {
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
