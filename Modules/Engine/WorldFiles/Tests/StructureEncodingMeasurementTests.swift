import CryptoKit
import Diagnostics
import FileIO
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class StructureEncodingMeasurementTests: XCTestCase {
    func testMeasureStructureEncoding() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["STRUCTURA_STRUCTURE_ENCODING"] == "1", "Explicit structure encoding measurement")
        if let phase = environment["STRUCTURA_STRUCTURE_ENCODING_PHASE"], let input = environment["STRUCTURA_STRUCTURE_ENCODING_INPUT"] {
            try measure(phase, input: URL(fileURLWithPath: input))
            return
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Structura-Encoding-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let comparing = environment["STRUCTURA_STRUCTURE_ENCODING_COMPARE"] == "1"
        for count in [10_000, 100_000] {
            let input = folder.appendingPathComponent("\(count).nbt")
            try makeInput(count: count, at: input)
            let repetitions: Int
            if comparing {
                repetitions = count == 10_000 ? 40 : 20
            } else {
                repetitions = 3
            }
            for repetition in 0..<repetitions {
                let phases: [String]
                if comparing {
                    phases = repetition.isMultiple(of: 2) ? ["reference", "conversion"] : ["conversion", "reference"]
                } else {
                    phases = ["stages", "compact", "conversion"]
                }
                for phase in phases {
                    let process = Process()
                    let output = Pipe()
                    process.executableURL = URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Developer/usr/bin/xctest")
                    process.arguments = [
                        "-XCTest", "WorldFilesTests.StructureEncodingMeasurementTests/testMeasureStructureEncoding", Bundle(for: Self.self).bundleURL.path,
                    ]
                    process.environment = Dictionary(
                        uniqueKeysWithValues: [
                            "HOME", "PATH", "TMPDIR", "USER", "LOGNAME", "LANG", "DEVELOPER_DIR", "SDKROOT", "DYLD_FRAMEWORK_PATH", "DYLD_LIBRARY_PATH",
                        ].compactMap {
                            key in environment[key].map { (key, $0) }
                        })
                    process.environment?["STRUCTURA_STRUCTURE_ENCODING"] = "1"
                    process.environment?["STRUCTURA_STRUCTURE_ENCODING_PHASE"] = phase
                    process.environment?["STRUCTURA_STRUCTURE_ENCODING_INPUT"] = input.path
                    process.standardOutput = output
                    process.standardError = output
                    try process.run()
                    let log = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let text = String(decoding: log, as: UTF8.self)
                    XCTAssertEqual(process.terminationStatus, 0, text)
                    let record = try XCTUnwrap(text.split(separator: "\n").first { $0.hasPrefix("STRUCTURA_STRUCTURE_ENCODING_RESULT ") }, text)
                    let json = Data(record.dropFirst("STRUCTURA_STRUCTURE_ENCODING_RESULT ".count).utf8)
                    var result = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
                    result["count"] = count
                    result["repetition"] = repetition
                    result["pid"] = process.processIdentifier
                    try writeResult(result, prefix: "STRUCTURA_STRUCTURE_ENCODING_SAMPLE ")
                }
            }
        }
    }

    private func makeInput(count: Int, at file: URL) throws {
        var positions: [Int32] = []
        positions.reserveCapacity(count * 3)
        var extras: [Int: NBTCompound] = [:]
        for index in 0..<count {
            positions += [Int32(index % 100), Int32(index / 10_000), Int32(index / 100 % 100)]
            if index.isMultiple(of: 997) {
                extras[index] = NBTCompound(["ForeignShort": .short(-7), "ForeignEmpty": .list(type: 11, []), "ForeignName": .string("e\u{301}")])
            }
        }
        let root: NBT = .compound([
            "DataVersion": .int(3955), "size": .list(type: 3, [.int(100), .int(Int32(count / 10_000)), .int(100)]),
            "palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])]),
            "entities": .list(type: 10, []), "ForeignLong": .long(9_007_199_254_740_993), "ForeignEmpty": .list(type: 12, []),
        ])
        let blocks = StructureBlocks(positions: positions, states: [Int32](repeating: 0, count: count), extras: extras)
        try StructureFormat.writeRoot(StructureFormat.fullRoot(root, blocks: blocks), to: file)
    }

    private func measure(_ phase: String, input: URL) throws {
        var result: [String: Any] = ["phase": phase]
        result["fixture_digest"] = SHA256.hash(data: try Data(contentsOf: input)).map { String(format: "%02x", $0) }.joined()
        result["os_version"] = ProcessInfo.processInfo.operatingSystemVersionString
        result["processor_count"] = ProcessInfo.processInfo.processorCount
        result["physical_memory_bytes"] = ProcessInfo.processInfo.physicalMemory
        result["thermal_before"] = ProcessInfo.processInfo.thermalState.rawValue
        result["memory_before"] = try XCTUnwrap(ProcessMemory.read()).fields
        let started = ContinuousClock.now
        if phase == "conversion" || phase == "reference" {
            let output = input.deletingLastPathComponent().appendingPathComponent("converted.nbt")
            let converted: ConversionResult
            if phase == "reference" {
                converted = try referenceConversion(input, to: output)
            } else {
                converted = try StructureConversion.convert(input, to: output)
            }
            result["total_ms"] = milliseconds(started.duration(to: .now))
            result["memory_after"] = try XCTUnwrap(ProcessMemory.read()).fields
            XCTAssertTrue(converted.warnings.isEmpty)
            XCTAssertEqual(try Data(contentsOf: output), try Data(contentsOf: input))
            try FileManager.default.removeItem(at: output)
        } else {
            let inputBytes = try Data(contentsOf: input)
            let loaded = try StructureFormat.load(inputBytes, format: .nbt)
            result["load_ms"] = milliseconds(started.duration(to: .now))
            result["memory_loaded"] = try XCTUnwrap(ProcessMemory.read()).fields
            let fullRoot: NBT?
            if phase == "stages" {
                let rebuilding = ContinuousClock.now
                fullRoot = StructureFormat.fullRoot(loaded.root, blocks: loaded.blocks)
                result["full_root_ms"] = milliseconds(rebuilding.duration(to: .now))
                result["memory_full_root"] = try XCTUnwrap(ProcessMemory.read()).fields
            } else {
                fullRoot = nil
            }
            let encoding = ContinuousClock.now
            let encoded: Data
            if let fullRoot {
                encoded = try NBTWriter.encode(fullRoot)
            } else {
                encoded = try NBTWriter.encode(loaded.root, blocks: XCTUnwrap(loaded.blocks))
            }
            result["encode_ms"] = milliseconds(encoding.duration(to: .now))
            result["memory_encoded"] = try XCTUnwrap(ProcessMemory.read()).fields
            let compressing = ContinuousClock.now
            let compressed = try Deflater.encode(encoded, gzip: true)
            result["compress_ms"] = milliseconds(compressing.duration(to: .now))
            result["total_ms"] = milliseconds(started.duration(to: .now))
            result["memory_after"] = try XCTUnwrap(ProcessMemory.read()).fields
            result["encoded_bytes"] = encoded.count
            result["compressed_bytes"] = compressed.count
            withExtendedLifetime((loaded, fullRoot, encoded)) {}
            XCTAssertEqual(compressed, inputBytes)
        }
        result["thermal_after"] = ProcessInfo.processInfo.thermalState.rawValue
        try writeResult(result, prefix: "STRUCTURA_STRUCTURE_ENCODING_RESULT ")
    }

    private func writeResult(_ result: [String: Any], prefix: String) throws {
        let json = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        var line = Data(("\n" + prefix).utf8)
        line.append(json)
        line.append(10)
        try FileHandle.standardOutput.write(contentsOf: line)
    }

    private func referenceConversion(_ input: URL, to output: URL) throws -> ConversionResult {
        guard input.resolvingSymlinksInPath().standardizedFileURL != output.resolvingSymlinksInPath().standardizedFileURL,
            StructureFileFormat(fileExtension: output.pathExtension) == .nbt
        else { throw WorldError.invalid("The encoding measurement requires separate native Java NBT files") }
        let bytes = try BoundedFile.read(input, limit: IOLimits.structureBytes, reason: "Structure exceeds 64 MiB")
        let loaded = try StructureFormat.load(bytes, format: .nbt)
        let value = try StructureFormat.read(loaded.root, blocks: loaded.blocks)
        try LegacyBlockContext.validateGameOutput(value)
        let fullRoot = StructureFormat.fullRoot(loaded.root, blocks: loaded.blocks)
        try StructureFormat.writeRoot(fullRoot, to: output)
        return ConversionResult(warnings: [], output: output.path)
    }

    private func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}
