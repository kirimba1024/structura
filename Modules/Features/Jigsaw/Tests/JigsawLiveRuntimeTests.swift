import CryptoKit
import Darwin
import Formats
import Foundation
import Jigsaw
import JigsawCore
import TestSupport
import WorldModel
import XCTest

@MainActor final class JigsawLiveRuntimeTests: XCTestCase {
    func testStopReapsRealMinecraftAndKeepsThePreviousAssembly() async throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_JIGSAW_LIVE"] == "1" else {
            throw XCTSkip("Explicit permission for local Minecraft and the accepted EULA is required")
        }
        let file = try TestResources.repositoryURL("build/minecraft-runtime/1.21.1/runtime.json")
        let configuration = try JSONDecoder().decode(Runtime.self, from: Data(contentsOf: file))
        let workspace = JigsawWorkspace()
        try await workspace.openExample().value
        workspace.runtimeJava = URL(fileURLWithPath: configuration.java)
        workspace.runtimeServer = URL(fileURLWithPath: configuration.server)
        workspace.runtimeEula = URL(fileURLWithPath: configuration.eula)
        let baseline = try previewDirectories()
        let previous = workspace.project
        let operation = workspace.generateAssembly(seed: 123)
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        var pid: Int32?
        while workspace.busy, ProcessInfo.processInfo.systemUptime < deadline, pid == nil {
            for directory in try previewDirectories().subtracting(baseline) {
                if let bytes = try? Data(contentsOf: directory.appendingPathComponent("process.json")),
                    let record = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]
                {
                    pid = (record["pid"] as? NSNumber)?.int32Value
                }
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        let started = ProcessInfo.processInfo.systemUptime
        workspace.cancel()
        do {
            try await operation.value
            XCTFail("Stop must cancel the real Minecraft worker")
        } catch is CancellationError {}
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        let server = try XCTUnwrap(pid, workspace.error)
        let reaped = Darwin.kill(server, 0) == -1 && errno == ESRCH
        let removed = try previewDirectories() == baseline
        XCTAssertTrue(reaped)
        XCTAssertTrue(removed)
        XCTAssertEqual(workspace.project, previous)
        XCTAssertFalse(workspace.busy)
        XCTAssertTrue(workspace.error.isEmpty, workspace.error)
        let output = try TestResources.repositoryURL("build/dev/evidence/jigsaw-live/stop.json")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let report: [String: Any] = [
            "scope": "Real official Java/server process cancelled during startup through JigsawWorkspace; no native input claim.",
            "pid": server, "stop_seconds": elapsed, "server_reaped": reaped, "temporary_world_removed": removed,
            "previous_assembly_unchanged": workspace.project == previous, "server_sha256": configuration.serverSHA256,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]).write(to: output)
    }

    func testNaturalVariationsRepeatSourceBlocksAndReleaseTheirTemporaryWorlds() async throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_JIGSAW_LIVE"] == "1" else {
            throw XCTSkip("Explicit permission for local Minecraft and the accepted EULA is required")
        }
        let runtime = try TestResources.repositoryURL("build/minecraft-runtime/1.21.1/runtime.json")
        let configuration = try JSONDecoder().decode(Runtime.self, from: Data(contentsOf: runtime))
        let output = try TestResources.repositoryURL("build/dev/evidence/jigsaw-live")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("JigsawAcceptance-" + UUID().uuidString + ".structurajigsaw")
        defer { try? FileManager.default.removeItem(at: source) }
        let project = try JigsawExample.preparedProject(id: "acceptance:rooms")
        _ = try JigsawProjectFiles.save(project, to: source, expected: nil)
        let sourceBytes = try Data(contentsOf: source)
        let workspace = JigsawWorkspace()
        try await workspace.open(source).value
        workspace.runtimeJava = URL(fileURLWithPath: configuration.java)
        workspace.runtimeServer = URL(fileURLWithPath: configuration.server)
        workspace.runtimeEula = URL(fileURLWithPath: configuration.eula)
        let baseline = try previewDirectories()
        var records: [[String: Any]] = []
        var signatures: [String] = []
        defer {
            let report: [String: Any] = [
                "scope":
                    "Real Minecraft natural generation through the viewer worker; sequential seeds, source-covered block equality, sampled temporary disk and Java RSS. No input-to-present claim.",
                "source_sha256": hash(sourceBytes), "server_sha256": configuration.serverSHA256,
                "process_pid": ProcessInfo.processInfo.processIdentifier, "runs": records,
                "fixed_seed_matches": signatures.count >= 2 && signatures[0] == signatures[1],
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]) {
                try? data.write(to: output.appendingPathComponent("runtime.json"))
            }
        }
        for seed: Int64 in [42, 42, 17, 99] {
            let previous = workspace.project
            let started = ProcessInfo.processInfo.systemUptime
            let operation = workspace.generateAssembly(seed: seed)
            let acknowledged = ProcessInfo.processInfo.systemUptime - started
            XCTAssertTrue(workspace.busy)
            XCTAssertEqual(workspace.project, previous)
            let samples = try await observe(workspace, baseline: baseline)
            try await operation.value
            let ready = ProcessInfo.processInfo.systemUptime - started
            let accepted = try XCTUnwrap(workspace.project, workspace.error)
            let assembly = try XCTUnwrap(accepted.assembly)
            XCTAssertEqual(assembly.seed, seed)
            XCTAssertFalse(assembly.instances.isEmpty)
            XCTAssertNotNil(assembly.rendered)
            let signature = try verifyBlocks(accepted)
            signatures.append(signature.absolute)
            let result = try latestJSON("result")
            let process = try latestJSON("process")
            let pid = try XCTUnwrap((process["pid"] as? NSNumber)?.int32Value)
            XCTAssertEqual(process["status"] as? String, "stopped")
            XCTAssertEqual(result["mode"] as? String, "natural")
            let reaped = Darwin.kill(pid, 0) == -1 && errno == ESRCH
            let removed = try previewDirectories() == baseline
            XCTAssertTrue(reaped)
            XCTAssertTrue(removed)
            XCTAssertEqual(try Data(contentsOf: source), sourceBytes)
            let placements = assembly.instances.map { instance -> [String: Any] in
                ["part": instance.part, "position": [instance.position.x, instance.position.y, instance.position.z], "turns": instance.turns]
            }
            var usage = rusage()
            _ = getrusage(RUSAGE_SELF, &usage)
            records.append([
                "seed": seed, "ready_seconds": ready, "request_acknowledged_ms": acknowledged * 1000,
                "semantic_sha256": signature.absolute, "layout_sha256": signature.relative, "checked_source_cells": signature.cells,
                "placements": placements, "connections": assembly.connections.count,
                "runtime": result, "process": process, "sampled_peak_disk_bytes": samples.disk,
                "sampled_peak_java_rss_bytes": samples.rss, "sample_count": samples.count,
                "harness_cumulative_peak_rss_bytes": usage.ru_maxrss, "world_removed": removed, "server_reaped": reaped,
            ])
            print("JIG08 live seed \(seed): \(ready) s, \(assembly.instances.count) pieces, \(signature.absolute)")
        }
        XCTAssertEqual(signatures[0], signatures[1], "A fixed seed must repeat placements, rotations and source-covered blocks")
    }

    private struct Runtime: Decodable {
        let java: String
        let server: String
        let eula: String
        let serverSHA256: String

        enum CodingKeys: String, CodingKey {
            case java, server, eula
            case serverSHA256 = "server_sha256"
        }
    }

    private struct Samples: Sendable {
        var disk = 0
        var rss = 0
        var count = 0
    }

    private func observe(_ workspace: JigsawWorkspace, baseline: Set<URL>) async throws -> Samples {
        var result = Samples()
        let deadline = ProcessInfo.processInfo.systemUptime + 220
        while workspace.busy, ProcessInfo.processInfo.systemUptime < deadline {
            let directories = try previewDirectories().subtracting(baseline)
            XCTAssertLessThanOrEqual(directories.count, 1)
            for directory in directories {
                let sample = await Task.detached { Self.sample(directory) }.value
                result.disk = max(result.disk, sample.disk)
                result.rss = max(result.rss, sample.rss)
                result.count += 1
            }
            try await Task.sleep(for: .seconds(1))
        }
        if workspace.busy {
            workspace.cancel()
            XCTFail("The viewer exceeded its runtime deadline")
        }
        return result
    }

    private nonisolated static func sample(_ directory: URL) -> Samples {
        var value = Samples()
        if let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
            for case let file as URL in files {
                if let attributes = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), attributes.isRegularFile == true {
                    value.disk += attributes.fileSize ?? 0
                }
            }
        }
        if let data = try? Data(contentsOf: directory.appendingPathComponent("process.json")),
            let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let pid = record["pid"] as? NSNumber
        {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/ps")
            process.arguments = ["-p", pid.stringValue, "-o", "rss="]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            if (try? process.run()) != nil {
                let output = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                value.rss = (Int(String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) * 1024
            }
        }
        return value
    }

    private func verifyBlocks(_ project: JigsawProject) throws -> (absolute: String, relative: String, cells: Int) {
        var expectedProject = project
        expectedProject.assembly?.rendered = nil
        let expected = try JigsawScene.prepare(expectedProject)
        let actual = try JigsawScene.prepare(project)
        XCTAssertEqual(actual.origin, expected.origin)
        XCTAssertEqual(actual.blocks.size, expected.blocks.size)
        guard actual.origin == expected.origin, actual.blocks.size == expected.blocks.size else { throw WorldError.invalid("Generated bounds differ") }
        var semantic = Data()
        var relative = Data()
        let assembly = try XCTUnwrap(project.assembly)
        func placements(relativeTo origin: BlockPosition) -> Data {
            Data(
                assembly.instances.map { instance in
                    let p = instance.position - origin
                    return "\(instance.part):\(p.x),\(p.y),\(p.z):\(instance.turns)\n"
                }.sorted().joined().utf8)
        }
        semantic.append(placements(relativeTo: .zero))
        relative.append(placements(relativeTo: actual.origin))
        var mismatches: [Int] = []
        var checked = 0
        for (index, entry) in expected.blocks.indices.enumerated() where entry != BlockClipboard.omitted {
            let state = expected.blocks.palette[Int(entry)]
            let rendered = actual.blocks.indices[index]
            if rendered == BlockClipboard.omitted || actual.blocks.palette[Int(rendered)] != state { mismatches.append(index) }
            let properties = state.properties.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value }.joined(separator: ",")
            let cell = Data("\(index):\(state.name)[\(properties)]\n".utf8)
            semantic.append(cell)
            relative.append(cell)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 0)
        XCTAssertTrue(mismatches.isEmpty, "\(mismatches.count) generated cells differ from source placement; first: \(mismatches.prefix(8))")
        guard mismatches.isEmpty else { throw WorldError.invalid("Generated blocks differ from the source templates") }
        return (hash(semantic), hash(relative), checked)
    }

    private var preview: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Structura/JigsawPreview") }

    private func previewDirectories() throws -> Set<URL> {
        guard FileManager.default.fileExists(atPath: preview.path) else { return [] }
        return Set(
            try FileManager.default.contentsOfDirectory(at: preview, includingPropertiesForKeys: [.isDirectoryKey]).filter {
                (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            })
    }

    private func latestJSON(_ name: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: preview.appendingPathComponent("latest-" + name + ".json"))) as? [String: Any])
    }

    private func hash(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
}
