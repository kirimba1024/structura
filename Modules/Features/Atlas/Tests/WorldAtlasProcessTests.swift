import Atlas
import AtlasCore
import Darwin
import Foundation
import XCTest

final class WorldAtlasProcessTests: XCTestCase {
    func testInvalidTileKeysAreRejectedInEveryWorkerEventThatCarriesThem() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 256)
        let manifest = WorldAtlasManifest(
            world: request.world, sourceFingerprint: String(repeating: "a", count: 64), sourceKey: String(repeating: "b", count: 64),
            level: 2, bounds: [0, 0, 15, 15], tiles: [key], columns: 1)
        for event in [WorldAtlasEvent.tile(key), .removed([key]), .completed(manifest)] {
            let json = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
            XCTAssertTrue(json.contains("\"side\":256"))
            let damaged = json.replacingOccurrences(of: "\"side\":256", with: "\"side\":\(Int.max)")
            let payload = Data(("STRUCTURA_ATLAS " + damaged).utf8).base64EncodedString()
            let executable = try script("import base64\nprint(base64.b64decode('\(payload)').decode(),flush=True)\n", root: root)
            do {
                for try await _ in WorldAtlasProcess.events(request: request, executable: executable) {
                    XCTFail("An invalid tile key reached the atlas consumer")
                }
                XCTFail("The worker accepted an invalid tile key")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("Invalid atlas tile coordinates or scale"), error.localizedDescription)
            }
        }
        await WorldAtlasProcess.waitUntilIdle()
    }

    func testViewportRequestsReachTheRunningWorkerAndIdleCancellationReleasesIt() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let received = root.appendingPathComponent("viewport.json")
        let executable = try script(
            "import sys,json,pathlib\nfor line in sys.stdin:\n json.loads(line)\n pathlib.Path('\(received.path)').write_text(line)\n", root: root)
        let control = WorldAtlasProcess.Control()
        let first = WorldAtlasDemand(viewport: .init(center: .zero, blocksPerPoint: 4), size: .init(64, 64), displayScale: 1)
        let second = WorldAtlasDemand(viewport: .init(center: .init(1000, -1000), blocksPerPoint: 1), size: .init(64, 64), displayScale: 2)
        control.update(first)
        let task = Task {
            do {
                for try await _ in WorldAtlasProcess.events(request: request, executable: executable, control: control) {}
                XCTFail("An idle worker should remain available until cancellation")
            } catch is CancellationError {} catch { XCTFail(error.localizedDescription) }
        }
        defer {
            control.cancel()
            task.cancel()
        }
        func delivered(_ expected: WorldAtlasDemand) async throws -> Bool {
            for _ in 0..<200 {
                if let data = try? Data(contentsOf: received), let value = try? JSONDecoder().decode(WorldAtlasDemand.self, from: data), value == expected {
                    return true
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            return false
        }
        let initial = try await delivered(first)
        XCTAssertTrue(initial)
        control.update(second)
        let updated = try await delivered(second)
        XCTAssertTrue(updated)
        control.cancel()
        await task.value
        await WorldAtlasProcess.waitUntilIdle()
    }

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

    func testSlowConsumerReceivesTheIndexAndEveryPublishedTile() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 256)
        let source = String(repeating: "b", count: 64)
        let index = WorldAtlasIndex(sourceKey: source, level: 2, bounds: [0, 0, 15, 15], columns: 1, totalTiles: 1)
        let manifest = WorldAtlasManifest(
            world: request.world, sourceFingerprint: String(repeating: "a", count: 64), sourceKey: source,
            level: 2, bounds: [0, 0, 15, 15], tiles: [key], columns: 1)
        let sent = root.appendingPathComponent("sent")
        let burst = try emit(.indexed(index)) + (0..<160).map { _ in try emit(.tile(key)) }.joined() + emit(.completed(manifest))
        let executable = try script(
            "import base64\n" + emit(.progress(WorldAtlasProgress(phase: .checking, completed: 0, total: nil)))
                + burst + "open('\(sent.path)', 'w').close()\n", root: root)
        var iterator = WorldAtlasProcess.events(request: request, executable: executable).makeAsyncIterator()
        guard case .progress? = try await iterator.next() else { return XCTFail("The worker did not start with progress") }
        let deadline = ContinuousClock.now + .seconds(5)
        while !FileManager.default.fileExists(atPath: sent.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: sent.path))
        try await Task.sleep(for: .milliseconds(100))
        var indexed = false
        var tiles = 0
        var completed = false
        while let event = try await iterator.next() {
            switch event {
            case .indexed(let value):
                XCTAssertEqual(value.sourceKey, source)
                indexed = true
            case .tile(let value):
                XCTAssertTrue(indexed, "A tile arrived without its source index")
                XCTAssertEqual(value, key)
                tiles += 1
            case .completed:
                completed = true
            default: break
            }
        }
        XCTAssertTrue(indexed)
        XCTAssertEqual(tiles, 160)
        XCTAssertTrue(completed)
    }

    func testLeavingTheStreamStopsTheWorker() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let pidFile = root.appendingPathComponent("worker.pid")
        let executable = try script(
            "import base64, os, time\nopen('\(pidFile.path)', 'w').write(str(os.getpid()))\n"
                + emit(.progress(WorldAtlasProgress(phase: .checking, completed: 0, total: nil)))
                + "while True:\n    time.sleep(0.05)\n", root: root)
        let sample = Task {
            for try await _ in WorldAtlasProcess.events(request: request, executable: executable) { return }
        }
        try await sample.value
        await WorldAtlasProcess.waitUntilIdle()
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile, encoding: .utf8)))
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }

    func testStderrIsDrainedWithoutExceedingItsCaptureBudget() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = try script(
            "import sys\nsys.stderr.write('E' * (128 * 1024))\nsys.stderr.flush()\nsys.exit(7)\n", root: root)
        do {
            for try await _ in WorldAtlasProcess.events(request: request, executable: executable) {}
            XCTFail("A failed worker was accepted")
        } catch {
            XCTAssertEqual(error.localizedDescription.count, 16_384)
            XCTAssertTrue(error.localizedDescription.allSatisfy { $0 == "E" })
        }
        await WorldAtlasProcess.waitUntilIdle()
    }

    func testOversizedMessageStopsItsWorker() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let pidFile = root.appendingPathComponent("worker.pid")
        let executable = try script(
            "import os, sys, time\nopen('\(pidFile.path)', 'w').write(str(os.getpid()))\n"
                + "sys.stdout.write('STRUCTURA_ATLAS ' + 'x' * ((2 << 20) + 1))\nsys.stdout.flush()\n"
                + "while True:\n    time.sleep(0.05)\n", root: root)
        do {
            for try await _ in WorldAtlasProcess.events(request: request, executable: executable) {}
            XCTFail("An oversized atlas message was accepted")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("message limit"))
        }
        await WorldAtlasProcess.waitUntilIdle()
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile, encoding: .utf8)))
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }

    func testBurstLargerThanThePipeCompletesAfterTheConsumerResumes() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 256)
        let source = String(repeating: "b", count: 64)
        let manifest = WorldAtlasManifest(
            world: request.world, sourceFingerprint: String(repeating: "a", count: 64), sourceKey: source,
            level: 2, bounds: [0, 0, 15, 15], tiles: [key], columns: 1)
        let executable = try script(
            "import base64\n"
                + emit(.indexed(WorldAtlasIndex(sourceKey: source, level: 2, bounds: [0, 0, 15, 15], columns: 1, totalTiles: 1)))
                + "for _ in range(1024):\n    " + emit(.tile(key))
                + emit(.completed(manifest)), root: root)
        var tiles = 0
        var completed = false
        for try await event in WorldAtlasProcess.events(request: request, executable: executable) {
            if case .indexed = event { try await Task.sleep(for: .milliseconds(100)) }
            if case .tile = event { tiles += 1 }
            if case .completed = event { completed = true }
        }
        XCTAssertEqual(tiles, 1024)
        XCTAssertTrue(completed)
    }

    func testAnotherWorkerCanReplaceAStreamBetweenReadRequests() async throws {
        let (root, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let pidFile = root.appendingPathComponent("previous.pid")
        let first = try script(
            "import base64, os, time\nopen('\(pidFile.path)', 'w').write(str(os.getpid()))\n"
                + emit(.progress(WorldAtlasProgress(phase: .checking, completed: 0, total: nil)))
                + "while True:\n    time.sleep(0.05)\n", root: root)
        let stream = WorldAtlasProcess.events(request: request, executable: first)
        var iterator = stream.makeAsyncIterator()
        guard case .progress? = try await iterator.next() else { return XCTFail("The first worker did not start") }
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile, encoding: .utf8)))
        let replacement = WorldAtlasRequest(world: request.world, client: request.client, cache: request.cache)
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 256)
        let manifest = WorldAtlasManifest(
            world: request.world, sourceFingerprint: String(repeating: "a", count: 64), sourceKey: String(repeating: "b", count: 64),
            level: 2, bounds: [0, 0, 15, 15], tiles: [key], columns: 1)
        let second = try script("import base64\n" + emit(.completed(manifest)), root: root)
        let ended = expectation(description: "Replacement completed while the first consumer was idle")
        let next = Task {
            defer { ended.fulfill() }
            for try await _ in WorldAtlasProcess.events(request: replacement, executable: second) {}
        }
        await fulfillment(of: [ended], timeout: 5)
        do {
            _ = try await iterator.next()
            XCTFail("A replaced atlas stream ended without cancellation")
        } catch is CancellationError {}
        try await next.value
        withExtendedLifetime(stream) {}
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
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
