import Darwin
import Formats
import Foundation
import Jigsaw
import JigsawCore
import TestSupport
import WorldModel
import XCTest

@MainActor final class JigsawRuntimeTests: XCTestCase {
    func testRuntimePreflightChecksVersionAndExistingEULAWithoutStartingMinecraft() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let jar = root.appendingPathComponent("fixture.jar")
        try serverArchive(version: "1.21.1").write(to: jar)
        XCTAssertEqual(try JigsawRuntime.validateServer(jar).count, 64)
        try serverArchive(version: "1.21.2").write(to: jar)
        XCTAssertThrowsError(try JigsawRuntime.validateServer(jar))
        let eula = root.appendingPathComponent("fixture-eula.txt")
        for value in ["eula=false\n", "eula=true\neula=false\n", "# eula=true\n", "eula=true\neula=true\n"] {
            try Data(value.utf8).write(to: eula)
            XCTAssertThrowsError(try JigsawRuntime.acceptedEula(eula))
        }
        try Data("# Test fixture only\neula=true\n".utf8).write(to: eula)
        XCTAssertFalse(try JigsawRuntime.acceptedEula(eula).isEmpty)
    }

    func testStopWaitsForTheOwnedConsoleProcessAndReapsIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let java = root.appendingPathComponent("console-protocol-fixture.sh")
        let script = #"""
            #!/bin/sh
            if [ "$1" = "-version" ]; then
                printf 'openjdk version "21.0.10"\n'
                exit 0
            fi
            printf '[Fixture/INFO]: Starting minecraft server version 1.21.1\n'
            printf '[Fixture/INFO]: Done (0.0s)!\n'
            while IFS= read -r line; do
                if [ "$line" = "stop" ]; then
                    sleep 0.15
                    exit 0
                fi
            done
            """# + "\n"
        try Data(script.utf8).write(to: java)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: java.path)
        let jar = root.appendingPathComponent("fixture-server.jar")
        let eula = root.appendingPathComponent("fixture-eula.txt")
        try serverArchive(version: "1.21.1").write(to: jar)
        try Data("# Protocol test fixture; no Minecraft runtime\neula=true\n".utf8).write(to: eula)
        let workspace = JigsawWorkspace()
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        XCTAssertTrue(workspace.error.isEmpty)
        let configuration = JigsawRuntimeConfiguration(java: java, server: jar, eula: eula)
        let previous = try existingTests()
        workspace.test(configuration)
        let deadline = Date(timeIntervalSinceNow: 10)
        var record: URL?
        while record == nil && workspace.busy && Date() < deadline {
            let added = try existingTests().subtracting(previous)
            record = added.map { $0.appendingPathComponent("process.json") }.first { FileManager.default.fileExists(atPath: $0.path) }
            try await Task.sleep(for: .milliseconds(30))
        }
        let file = try XCTUnwrap(record, workspace.error)
        let value = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        let pid = try XCTUnwrap((value["pid"] as? NSNumber)?.int32Value)
        workspace.cancel()
        XCTAssertTrue(workspace.busy, "Stop must keep ownership until the worker has reaped the server")
        await workspace.waitUntilIdle()
        XCTAssertFalse(workspace.busy)
        XCTAssertNil(workspace.lastTest)
        XCTAssertTrue(workspace.error.isEmpty)
        XCTAssertTrue(workspace.message.contains("cancelled"))
        XCTAssertEqual(Darwin.kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
        let final = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        XCTAssertEqual(final["status"] as? String, "cancelled")
        try FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    func testWorldCopyPreservesTheSourceAndRefusesSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("source")
        let copy = root.appendingPathComponent("copy")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let level = NBT.compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Read-only fixture")])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: source.appendingPathComponent("level.dat"))
        let marker = source.appendingPathComponent("foreign.dat")
        try Data([1, 2, 3]).write(to: marker)
        let before = try JigsawWorldCopy.inventory(source)
        XCTAssertEqual(try JigsawWorldCopy.copy(source, to: copy), before)
        XCTAssertEqual(try JigsawWorldCopy.inventory(source), before)
        try Data([4, 5]).write(to: copy.appendingPathComponent("foreign.dat"))
        XCTAssertEqual(try Data(contentsOf: marker), Data([1, 2, 3]))
        try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("link.dat"), withDestinationURL: marker)
        XCTAssertThrowsError(try JigsawWorldCopy.copy(source, to: root.appendingPathComponent("refused")))
    }

    private func serverArchive(version: String) throws -> Data {
        try TestResources.archive([
            ("META-INF/MANIFEST.MF", Data("Manifest-Version: 1.0\r\nMain-Class: net.minecraft.bundler.Main\r\n".utf8)),
            ("META-INF/versions.list", Data(("fixture\t" + version + "\t" + version + "/server.jar\n").utf8)),
            ("META-INF/versions/" + version + "/server.jar", Data([0])),
        ]).data
    }

    private func existingTests() throws -> Set<URL> {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Structura/JigsawTests")
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return Set(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))
    }
}
