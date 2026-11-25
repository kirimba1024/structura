import Batch
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class BatchStructureSelectionTests: XCTestCase {
    private let value = BlockClipboard(
        dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])

    func testBatchRejectsSelectorsThatDoNotApplyToTheActualContainer() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in ["nbt", "snbt", "schem", "litematic", "mcstructure", "schematic"] {
            let input = folder.appendingPathComponent("source." + format)
            try StructureFormat.write(value, to: input)
            let original = try Data(contentsOf: input)
            var selectors = [("--region", "Missing", format == "litematic" ? "region not found" : "Region selection")]
            if format != "nbt", format != "snbt" {
                selectors += [("--palette", "0", "Palette selection"), ("--palette", "1", "Palette selection")]
            }
            for command in ["fill", "convert"] {
                for (flag, selected, message) in selectors {
                    let output = folder.appendingPathComponent("\(format)-\(command)-\(flag)-\(selected).nbt")
                    try await refuses([command, "--input", input.path, "--output", output.path, flag, selected], output: output, message: message)
                    XCTAssertEqual(try Data(contentsOf: input), original)
                }
            }
            if ["schem", "litematic", "schematic"].contains(format) {
                let disguised = folder.appendingPathComponent("disguised-\(format).nbt")
                try original.write(to: disguised)
                let output = folder.appendingPathComponent("disguised-\(format)-result.nbt")
                try await refuses(
                    ["fill", "--input", disguised.path, "--output", output.path, "--palette", "0"], output: output, message: "Palette selection")
                XCTAssertEqual(try Data(contentsOf: disguised), original)
            }
        }
    }

    func testWorldBatchRejectsRegionAndEvenPaletteZeroBeforeAnOperation() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let region = world.appendingPathComponent("region/r.0.0.mca")
        let original = try Data(contentsOf: region)
        for command in ["fill", "analyze"] {
            for (flag, selected) in [("--region", "Missing"), ("--palette", "0"), ("--palette", "1")] {
                let output = world.appendingPathComponent("\(command)-\(flag)-\(selected).nbt")
                try await refuses(
                    [command, "--input", world.path, "--output", output.path, "--selection", "0,0,0:0,0,0", flag, selected],
                    output: output, message: "not available for worlds")
                XCTAssertEqual(try Data(contentsOf: region), original)
            }
        }
    }

    func testEverySpongeVersionRejectsPaletteSelectionInBinaryAndTextContainers() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for version in 1...3 {
            for format in ["schem", "snbt"] {
                let input = folder.appendingPathComponent("sponge-\(version)." + format)
                try StructureFormat.writeRoot(StructureFormat.root(value, spongeVersion: version), to: input)
                let original = try Data(contentsOf: input)
                for command in ["fill", "convert"] {
                    for palette in 0...1 {
                        let output = folder.appendingPathComponent("sponge-\(version)-\(format)-\(command)-\(palette).nbt")
                        try await refuses(
                            [command, "--input", input.path, "--output", output.path, "--palette", String(palette)], output: output,
                            message: "Palette selection")
                        XCTAssertEqual(try Data(contentsOf: input), original)
                    }
                }
            }
        }
    }

    func testNamedLitematicFillChangesOnlyTheSelectedRegion() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        guard case .compound(var root) = try LitematicFormat.root(value),
            case .compound(let regions)? = root["Regions"], case .compound(var second)? = regions.values.first
        else { return XCTFail("Missing fixture region") }
        let first = NBT.compound(second)
        second["Position"] = .compound(["x": .int(4), "y": .int(0), "z": .int(0)])
        root["Regions"] = .compound(["A": first, "B": .compound(second)])
        let input = folder.appendingPathComponent("source.litematic")
        let output = folder.appendingPathComponent("filled.litematic")
        try StructureFormat.writeRoot(.compound(root), to: input)
        let original = try Data(contentsOf: input)
        _ = try await NativeBatch.run(
            BatchRequest(["fill", "--input", input.path, "--output", output.path, "--region", "B", "--block", "glass"]))
        let saved = try StructureFormat.decode(Data(contentsOf: output), format: .litematic)
        XCTAssertEqual(saved["Regions"]?["A"], first)
        XCTAssertEqual(try LitematicFormat.read(saved, region: "A").state(.zero)?.name, "minecraft:stone")
        XCTAssertEqual(try LitematicFormat.read(saved, region: "B").state(.zero)?.name, "minecraft:glass")
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    func testBatchConvertDistinguishesNoSelectorFromExplicitZeroAndOne() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        guard case .compound(var root) = try StructureFormat.root(value, spongeVersion: nil) else { return XCTFail("Missing fixture root") }
        let states = [value.palette[0], BlockState(name: "minecraft:glass", properties: [:])]
        root["palette"] = nil
        root["palettes"] = .list(type: 9, states.map { .list(type: 10, [$0.nbt]) })
        let input = folder.appendingPathComponent("source.nbt")
        try StructureFormat.writeRoot(.compound(root), to: input)
        let original = try Data(contentsOf: input)
        for format in ["nbt", "snbt"] {
            let copy = folder.appendingPathComponent("all." + format)
            let copied = try await NativeBatch.run(BatchRequest(["convert", "--input", input.path, "--output", copy.path, "--allow-loss"]))
            XCTAssertFalse(try warnings(copied).contains { $0.contains("Only alternate palette") })
            let full = try StructureFormat.decode(Data(contentsOf: copy), format: format == "nbt" ? .nbt : .snbt)
            XCTAssertEqual(full["palettes"], root["palettes"])
            for palette in 0...1 {
                let output = folder.appendingPathComponent("selected-\(palette)." + format)
                let arguments = ["convert", "--input", input.path, "--output", output.path, "--palette", String(palette)]
                try await refuses(arguments, output: output, message: "Only alternate palette \(palette) is exported")
                let report = try await NativeBatch.run(BatchRequest(arguments + ["--allow-loss"]))
                XCTAssertTrue(try warnings(report).contains("Only alternate palette \(palette) is exported"))
                let saved = try StructureFormat.decode(Data(contentsOf: output), format: format == "nbt" ? .nbt : .snbt)
                XCTAssertNil(saved["palettes"])
                XCTAssertEqual(try StructureFormat.read(saved).state(.zero), states[palette])
            }
        }
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    private func refuses(_ arguments: [String], output: URL, message: String) async throws {
        do {
            _ = try await NativeBatch.run(BatchRequest(arguments))
            XCTFail("Ignored input selection: " + arguments.joined(separator: " "))
        } catch { XCTAssertTrue(error.localizedDescription.contains(message), error.localizedDescription) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    private func warnings(_ report: String) throws -> [String] {
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(report.utf8)) as? [String: Any])
        return try XCTUnwrap(object["warnings"] as? [String])
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
