import Batch
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class BatchPreservationTests: XCTestCase {
    func testNativeBlockEditsKeepEveryExternalEntityTreeWithOrWithoutASelection() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in ["nbt", "snbt", "schem", "litematic"] {
            func entity(_ id: Int32, _ x: Double, _ y: Double) -> NBT {
                .compound([
                    "id": .string("minecraft:ocelot"), "UUID": .ints([0, 0, 0, id]),
                    "Pos": .list(type: 6, [.double(x), .double(y), .double(0.5)]),
                    "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: format == "snbt" ? 0 : 4, []),
                ])
            }
            guard case .compound(var parent) = entity(1, -0.28125, 1) else { return XCTFail("Invalid fixture") }
            parent["Passengers"] = .list(type: 10, [entity(2, -0.28125, 1.75)])
            let roots = [NBT.compound(parent), entity(3, 17.5, 1), entity(4, 0.5, 5.25)]
            let expected = try XCTUnwrap(EntityIdentity.indexed(roots))
            let input = folder.appendingPathComponent("source." + format)
            try StructureFormat.write(
                BlockClipboard(
                    dataVersion: 3955, size: SIMD3(repeating: 2), palette: [try BlockCatalog.resolve("stone")],
                    indices: Array(repeating: 0, count: 8), objects: [], entities: roots), to: input)
            let original = try Data(contentsOf: input)
            for command in ["fill", "replace"] {
                for selected in [false, true] {
                    let output = folder.appendingPathComponent("\(command)-\(selected)." + format)
                    var arguments = [command, "--input", input.path, "--output", output.path, "--block", "dirt"]
                    if command == "replace" { arguments += ["--from", "stone"] }
                    if selected { arguments += ["--selection", "0,0,0:0,0,0"] }
                    let report = try await NativeBatch.run(BatchRequest(arguments))
                    let result = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(report.utf8)) as? [String: Any])
                    XCTAssertEqual(result["warnings"] as? [String], [])
                    let saved = try StructureFormat.read(output)
                    XCTAssertEqual(saved.size, SIMD3(repeating: 2))
                    XCTAssertEqual(saved.state(.zero)?.name, "minecraft:dirt")
                    XCTAssertEqual(saved.state(BlockPosition(x: 1, y: 1, z: 1))?.name, selected ? "minecraft:stone" : "minecraft:dirt")
                    XCTAssertEqual(saved.entities?.count, roots.count)
                    XCTAssertEqual(try XCTUnwrap(EntityIdentity.indexed(saved.entities ?? [])), expected)
                    XCTAssertEqual(try Data(contentsOf: input), original)
                }
            }
        }
    }

    func testNativeFillAndTrimRejectDisguisedContainersBeforeCreatingAnOutput() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        try StructureFormat.write(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: []),
            to: input)
        let original = try Data(contentsOf: input)
        for command in ["fill", "trim"] {
            for format in ["litematic", "json"] {
                let output = folder.appendingPathComponent(command + "." + format)
                do {
                    _ = try await NativeBatch.run(BatchRequest([command, "--input", input.path, "--output", output.path]))
                    XCTFail("Native editing must preserve its container")
                } catch { XCTAssertTrue(error.localizedDescription.contains("convert"), error.localizedDescription) }
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                XCTAssertEqual(try Data(contentsOf: input), original)
            }
        }
    }

    func testAnalyzeRefusesUnknownLightPropertiesBeforeWritingAReport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("unknown-light.nbt")
        let output = folder.appendingPathComponent("unknown-light.json")
        let unknown = BlockClipboard(
            dataVersion: 3955, size: .init(2, 1, 1), palette: [.init(name: "minecraft:redstone_lamp", properties: ["lit": "unknown"]), .air],
            indices: [0, 1], objects: [])
        try StructureFormat.write(unknown, to: input)
        let before = try Data(contentsOf: input)
        do {
            _ = try await NativeBatch.run(BatchRequest(["analyze", "--input", input.path, "--output", output.path]))
            XCTFail("Unknown light state was reported as a valid light metric")
        } catch { XCTAssertTrue(error.localizedDescription.contains("lit"), error.localizedDescription) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(try Data(contentsOf: input), before)
        let validInput = folder.appendingPathComponent("lit.nbt")
        let validOutput = folder.appendingPathComponent("lit.json")
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: 3955, size: unknown.size, palette: [try BlockCatalog.resolve("redstone_lamp[lit=true]"), .air], indices: unknown.indices,
                objects: []),
            to: validInput)
        _ = try await NativeBatch.run(BatchRequest(["analyze", "--input", validInput.path, "--output", validOutput.path]))
        let report = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: validOutput)) as? [String: Any])
        let structure = try XCTUnwrap(report["structure"] as? [String: Any])
        XCTAssertEqual(structure["light_source_count"] as? Int, 1)
        XCTAssertEqual(structure["light_coverage"] as? Double, 1)
        XCTAssertEqual(try Data(contentsOf: input), before)
    }

    func testLegacyEditsCannotBypassConversionLossChecksThroughTheirOutputPath() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.schematic")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [try BlockCatalog.resolve("stone")], indices: [0, 0], objects: [])
        guard case .compound(var fields) = try LegacySchematic.root(value) else { return XCTFail("Invalid fixture") }
        fields["Foreign"] = .long(9_007_199_254_740_993)
        fields["WEOriginX"] = .int(-17)
        try StructureFormat.writeRoot(.compound(fields), to: input)
        let original = try Data(contentsOf: input)
        for command in ["fill", "trim", "cleanup"] {
            for format in ["nbt", "snbt", "schem", "litematic"] {
                let output = folder.appendingPathComponent(command + "." + format)
                let request = try BatchRequest([command, "--input", input.path, "--output", output.path])
                do {
                    _ = try await NativeBatch.run(request)
                    XCTFail("Legacy edit silently changed its format")
                } catch { XCTAssertTrue(error.localizedDescription.contains("convert"), error.localizedDescription) }
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                XCTAssertEqual(try Data(contentsOf: input), original)
            }
        }
        let output = folder.appendingPathComponent("filled.schematic")
        _ = try await NativeBatch.run(BatchRequest(["fill", "--input", input.path, "--output", output.path, "--block", "dirt"]))
        let saved = try StructureSource(file: output)
        XCTAssertEqual(saved.root["Foreign"], fields["Foreign"])
        XCTAssertEqual(saved.root["WEOriginX"], fields["WEOriginX"])
        XCTAssertEqual(saved.clipboard.state(.zero)?.name, "minecraft:dirt")
        let converted = folder.appendingPathComponent("converted.nbt")
        let result = try StructureConversion.convert(output, to: converted, strict: false)
        XCTAssertTrue(result.warnings.contains { $0.contains("Foreign") })
        XCTAssertEqual(try StructureFormat.read(converted).state(.zero)?.name, "minecraft:dirt")
        XCTAssertEqual(try Data(contentsOf: input), original)
    }
}
