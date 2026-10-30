import Atlas
import AtlasCore
import Darwin
import Foundation
import XCTest

final class WorldAtlasProcessTests: XCTestCase {
    private func fixture() throws -> (root: URL, request: WorldAtlasRequest) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (
            root,
            WorldAtlasRequest(
                world: root.appendingPathComponent("world"), client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"))
        )
    }
    private func script(_ text: String, root: URL) throws -> URL {
        let file = root.appendingPathComponent(UUID().uuidString + ".py")
        try ("#!/usr/bin/env python3\n" + text).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }
    private func emit(_ event: WorldAtlasEvent) throws -> String {
        let data = Data("STRUCTURA_ATLAS ".utf8) + (try JSONEncoder().encode(event))
        return "print(base64.b64decode('" + data.base64EncodedString() + "').decode(), flush=True)\n"
    }

    func testCompleteProtocolAndUnexpectedExitAreBounded() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 256)
        let manifest = WorldAtlasManifest(
            world: request.world, sourceFingerprint: String(repeating: "a", count: 64), sourceKey: String(repeating: "b", count: 64),
            level: 2, bounds: [0, 0, 15, 15], tiles: [key], columns: 1)
        let complete = try script("import base64\n" + emit(.completed(manifest)), root: root)
        var completed = false
        for try await event in WorldAtlasProcess.events(request: request, executable: complete) {
            if case .completed(let result) = event {
                XCTAssertEqual(result.sourceKey, manifest.sourceKey)
                completed = true
            }
        }
        XCTAssertTrue(completed)
        let failed = try script("import sys\nsys.stderr.write('Synthetic atlas failure')\nsys.exit(7)\n", root: root)
        do {
            for try await _ in WorldAtlasProcess.events(request: request, executable: failed) {}
            XCTFail("An atlas worker exit was accepted as complete")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Synthetic atlas failure")) }
        do {
            for try await _ in WorldAtlasProcess.events(request: request, executable: root.appendingPathComponent("missing")) {}
            XCTFail("A missing atlas executable was accepted")
        } catch {}
    }

    func testCancellationTerminatesTheChildBeforeTheNextWorkerStarts() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let pidFile = root.appendingPathComponent("worker.pid")
        let progress = try emit(.progress(WorldAtlasProgress(phase: .checking, completed: 0, total: nil)))
        let code = """
            import base64, os, signal, time
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
            open('\(pidFile.path)', 'w').write(str(os.getpid()))
            \(progress)
            while True:
                time.sleep(0.05)
            """
        let executable = try script(code, root: root)
        let started = expectation(description: "Worker started")
        let task = Task {
            for try await event in WorldAtlasProcess.events(request: request, executable: executable) {
                if case .progress = event { started.fulfill() }
            }
        }
        await fulfillment(of: [started], timeout: 5)
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile, encoding: .utf8)))
        let start = ProcessInfo.processInfo.systemUptime
        task.cancel()
        _ = try? await task.value
        await WorldAtlasProcess.waitUntilIdle()
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }

    func testInvalidProgressAndAnotherWorldCannotBePublishedAsVerifiedCoverage() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 256)
        let wrong = WorldAtlasManifest(
            world: root.appendingPathComponent("another-world"), sourceFingerprint: String(repeating: "a", count: 64),
            sourceKey: String(repeating: "b", count: 64), level: 2, bounds: [0, 0, 15, 15], tiles: [key], columns: 1)
        for event in [WorldAtlasEvent.progress(WorldAtlasProgress(phase: .building, completed: Int.max, total: nil)), .completed(wrong)] {
            let executable = try script("import base64\n" + emit(event), root: root)
            do {
                for try await _ in WorldAtlasProcess.events(request: request, executable: executable) { XCTFail("Invalid atlas coverage reached the client") }
                XCTFail("The atlas worker protocol accepted an invalid event")
            } catch {}
        }
    }
}
