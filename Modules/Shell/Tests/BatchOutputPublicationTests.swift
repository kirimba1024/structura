import Batch
import CryptoKit
import Darwin
import Formats
import Foundation
import WorldModel
import XCTest

final class BatchOutputPublicationTests: XCTestCase {
    func testConcurrentBatchCommandsPublishOneNewOutputAndKeepTheirInput() async throws {
        try await checkConcurrentOutputs()
    }

    private func checkConcurrentOutputs() async throws {
        for command in ["fill", "trim", "analyze", "distance", "convert", "recover-draft", "generate-ground", "generate-dome"] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: folder) }
            let input = folder.appendingPathComponent("source.nbt")
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(16, 2, 16), palette: [.init(name: "minecraft:stone", properties: [:])],
                indices: [UInt32](repeating: 0, count: 512), objects: [])
            try StructureFormat.write(value, to: input)
            let original = try Data(contentsOf: input)
            let format = command == "analyze" || command == "distance" ? "json" : command == "convert" ? "litematic" : "nbt"
            let output = folder.appendingPathComponent("output." + format)
            let batchInput = command == "recover-draft" ? try recoveryInput(input, in: folder) : input
            let request = try BatchRequest(arguments(command, input: batchInput, output: output))
            let results = await withTaskGroup(of: String?.self) { group in
                for _ in 0..<2 {
                    group.addTask {
                        do {
                            _ = try await NativeBatch.run(request)
                            return nil
                        } catch { return error.localizedDescription }
                    }
                }
                var results: [String?] = []
                for await result in group { results.append(result) }
                return results
            }
            XCTAssertEqual(results.filter { $0 == nil }.count, 1, command + ": " + results.map { $0 ?? "published" }.joined(separator: "; "))
            if format == "json" {
                XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(contentsOf: output)))
            } else {
                let saved = try StructureFormat.read(output)
                if command == "generate-ground" || command == "generate-dome" {
                    XCTAssertGreaterThan(saved.indices.count, value.indices.count)
                } else {
                    XCTAssertEqual(saved.size, value.size)
                }
            }
            XCTAssertEqual(try Data(contentsOf: input), original)
            if command == "recover-draft" { XCTAssertEqual(try Data(contentsOf: batchInput.appendingPathComponent("base.nbt")), original) }
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix(".structura-write-") })
        }
    }

    func testDanglingOutputLinkIsNotReplacedByAnyWritingBranch() async throws {
        try await checkDanglingOutputs()
    }

    private func checkDanglingOutputs() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        try StructureFormat.write(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: []),
            to: input)
        let original = try Data(contentsOf: input)
        let missing = folder.appendingPathComponent("missing")
        let recovery = try recoveryInput(input, in: folder)
        for command in ["fill", "trim", "analyze", "distance", "convert", "recover-draft", "generate-ground", "generate-dome"] {
            let format = command == "analyze" || command == "distance" ? "json" : "nbt"
            let output = folder.appendingPathComponent(command + "." + format)
            try FileManager.default.createSymbolicLink(at: output, withDestinationURL: missing)
            do {
                _ = try await NativeBatch.run(
                    BatchRequest(arguments(command, input: command == "recover-draft" ? recovery : input, output: output)))
                XCTFail("An existing link must keep ownership of the output name")
            } catch {
                let failure = error as NSError
                XCTAssertEqual(failure.domain, NSPOSIXErrorDomain)
                XCTAssertEqual(failure.code, Int(EEXIST), failure.localizedDescription)
            }
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: output.path), missing.path)
            XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
            XCTAssertEqual(try Data(contentsOf: input), original)
        }
    }

    private func arguments(_ command: String, input: URL, output: URL) -> [String] {
        var values = [command, "--input", input.path, "--output", output.path]
        if command == "generate-ground" || command == "generate-dome" {
            values += ["--seed", "17", "--depth", "4", "--rim", "0", "--clearance", "1"]
            if command == "generate-ground" { values += ["--bulge", "0", "--soil", "1"] }
        }
        return values
    }

    private func recoveryInput(_ input: URL, in folder: URL) throws -> URL {
        let bundle = folder.appendingPathComponent("legacy-draft")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
        let data = try Data(contentsOf: input)
        try data.write(to: bundle.appendingPathComponent("base.nbt"))
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let record: [String: Any] = ["schema": 1, "origin": [0, 0, 0], "files": ["base.nbt": digest]]
        let patch: [String: Any] = ["cells": [] as [Any], "entities": [:] as [String: Any]]
        for (name, value) in [("record.json", record), ("patch.json", patch)] {
            try JSONSerialization.data(withJSONObject: value).write(to: bundle.appendingPathComponent(name))
        }
        return bundle
    }
}
