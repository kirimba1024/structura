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

    func testNativeBatchPreservesOtherPalettesAndRefusesSharedDataLoss() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let barrel = try BlockCatalog.resolve("barrel")
        let object = BlockEntity(
            position: .zero,
            data: .compound([
                "id": .string("minecraft:barrel"),
                "Items": .list(type: 10, [.compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(64)])]),
                "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
            ]))
        let materials = try ["stone", "dirt"].enumerated().map { index, name -> NBT in
            guard case .compound(var fields) = try BlockCatalog.resolve(name).nbt else { throw WorldError.invalid("Missing fixture entry") }
            fields["Foreign"] = .long(101 + Int64(index))
            fields["Empty"] = .list(type: 4, [])
            return .compound(fields)
        }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 1, 1), palette: [barrel, try BlockCatalog.resolve("stone")], indices: [0, 1, BlockClipboard.omitted],
            objects: [object])
        guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil) else { return XCTFail("Missing fixture root") }
        fields["palette"] = nil
        fields["palettes"] = .list(type: 9, materials.map { .list(type: 10, [barrel.nbt, $0]) })
        let original = NBT.compound(fields)
        let input = folder.appendingPathComponent("source.nbt")
        try StructureFormat.writeRoot(original, to: input)
        let bytes = try Data(contentsOf: input)
        for selected in 0..<2 {
            let before = try StructureFormat.read(original, paletteIndex: 1 - selected)
            for command in ["fill", "replace"] {
                let output = folder.appendingPathComponent("\(selected)-\(command).nbt")
                var arguments = [
                    command, "--input", input.path, "--output", output.path, "--palette", String(selected), "--selection", "1,0,0:1,0,0", "--block", "glass",
                ]
                if command == "replace" { arguments += ["--from", selected == 0 ? "stone" : "dirt"] }
                let report = try await NativeBatch.run(BatchRequest(arguments))
                let result = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(report.utf8)) as? [String: Any])
                XCTAssertEqual(result["warnings"] as? [String], [])
                let source = try StructureSource(file: output, paletteIndex: 1 - selected)
                let saved = StructureFormat.fullRoot(source.root, blocks: source.blocks)
                let after = source.clipboard
                for x in 0..<3 { XCTAssertEqual(after.state(.init(x: x, y: 0, z: 0)), before.state(.init(x: x, y: 0, z: 0))) }
                XCTAssertEqual(after.objects, before.objects)
                let record = try XCTUnwrap(saved["blocks"]?.items.first { $0["pos"]?.items.first?.integer == 1 })
                let index = try XCTUnwrap(record["state"]?.integer)
                XCTAssertEqual(saved["palettes"]?.items[1 - selected].items[index], materials[1 - selected])
                XCTAssertEqual(try StructureFormat.read(saved, paletteIndex: selected).state(.init(x: 1, y: 0, z: 0))?.name, "minecraft:glass")
                XCTAssertEqual(try Data(contentsOf: input), bytes)
            }
            for x in [0, 2] {
                let output = folder.appendingPathComponent("\(selected)-refused-\(x).nbt")
                do {
                    _ = try await NativeBatch.run(
                        BatchRequest([
                            "fill", "--input", input.path, "--output", output.path, "--palette", String(selected),
                            "--selection", "\(x),0,0:\(x),0,0", "--block", "glass",
                        ]))
                    XCTFail("A batch edit changed another variant")
                } catch { XCTAssertTrue(error.localizedDescription.contains("another palette"), error.localizedDescription) }
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                XCTAssertEqual(try Data(contentsOf: input), bytes)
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
