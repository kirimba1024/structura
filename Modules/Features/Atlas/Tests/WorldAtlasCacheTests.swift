import Atlas
import AtlasCore
import Darwin
import Foundation
import Synchronization
import XCTest

final class WorldAtlasCacheTests: XCTestCase {
    private let a = String(repeating: "a", count: 64)
    private let b = String(repeating: "b", count: 64)
    private let c = String(repeating: "c", count: 64)
    private let quota = 32 << 20

    func testClearAndQuotaPressurePreserveTilesWhoseMatchingNamesContainInvalidKeys() throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        for (x, z, level, side) in [(0, 0, 2, Int.max), (0, 0, 17, 256), (4_000_000, 0, 2, 256)] {
            let key = ["x": x, "z": z, "level": level, "side": side]
            try write(a, root: root, world: world)
            let directory = root.appendingPathComponent(b)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let name = "\(side)-\(level)-\(x)-\(z).atlas"
            let file = directory.appendingPathComponent(name)
            let tile: [String: Any] = [
                "key": key, "sourceKey": b, "rgba": Data(), "known": Data(), "heightBytes": Data(), "linear": Data(), "weights": Data(),
                "columns": 0, "notGenerated": 0, "failed": 0, "knownSourceCells": 0, "issues": [], "checksum": Data(),
            ]
            let bytes = try PropertyListSerialization.data(fromPropertyList: tile, format: .binary, options: 0)
            try bytes.write(to: file)
            var cache: WorldAtlasCache? = try WorldAtlasCache(root: root, world: world, limit: quota, sourceKey: c)
            XCTAssertThrowsError(try XCTUnwrap(cache).reserve(quota, at: root.appendingPathComponent(c).appendingPathComponent("large.atlas")))
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            cache = nil
            XCTAssertNil(cache)
            try write(a, root: root, world: world)
            try WorldAtlasCache.clear(root: root, world: world)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(a).path))
            XCTAssertNil(try WorldAtlasCache.latest(root: root, world: world))
            try FileManager.default.removeItem(at: file)
        }
    }

    func testClearRecoversOwnedEmptyGenerationsBeyondTheOrdinaryScanLimit() throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        var cache: WorldAtlasCache? = try WorldAtlasCache(root: root, world: world, limit: quota, sourceKey: a)
        let template = try String(contentsOf: root.appendingPathComponent(a).appendingPathComponent("atlas.owner"), encoding: .utf8)
        cache = nil
        XCTAssertNil(cache)
        for index in 0..<2800 {
            let source = String(format: "%064x", index)
            let directory = root.appendingPathComponent(source)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try Data(template.replacingOccurrences(of: a, with: source).utf8).write(to: directory.appendingPathComponent("atlas.owner"))
            try Data().write(to: root.appendingPathComponent("use-" + source + ".lock"))
        }
        let foreign = root.appendingPathComponent(b)
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: false)
        let note = root.appendingPathComponent("foreign-note")
        try Data([42]).write(to: note)
        try WorldAtlasCache.clear(root: root, world: world)
        XCTAssertEqual(try Data(contentsOf: note), Data([42]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path))
        let remaining = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).map(\.lastPathComponent)
        XCTAssertEqual(Set(remaining), [b, "foreign-note", "atlas.owner", "atlas.writer"])
    }

    func testIncompleteOwnedGenerationIsRemovedAfterItsLeaseEndsAndForeignEmptyDirectoryStays() throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        var cache: WorldAtlasCache? = try WorldAtlasCache(root: root, world: world, limit: quota, sourceKey: a)
        let directory = root.appendingPathComponent(a)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("atlas.owner").path))
        var lease = try WorldAtlasCache.readLease(root: root, source: a, world: world)
        cache = nil
        XCTAssertNil(cache)
        let foreign = root.appendingPathComponent(b)
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: false)
        try WorldAtlasCache.clear(root: root, world: world)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertNotNil(lease)
        lease = nil
        try WorldAtlasCache.clear(root: root, world: world)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("use-" + a + ".lock").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path))
    }

    private func fixture() throws -> (base: URL, root: URL, world: URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let world = base.appendingPathComponent("world")
        try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
        return (base, base.appendingPathComponent("cache"), world)
    }

    @discardableResult private func write(_ source: String, root: URL, world: URL, complete: Bool = true) throws -> WorldAtlasManifest {
        let cache = try WorldAtlasCache(root: root, world: world, limit: quota, sourceKey: source)
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 256)
        let store = try AtlasTileStore(directory: root, sourceKey: source, world: world, willWrite: { try cache.reserve($0, at: $1) })
        let tile = AtlasTileAccumulator(key: key).finish(sourceKey: source, columns: 1)
        try store.write(tile)
        let manifest = WorldAtlasManifest(world: world, sourceFingerprint: a, sourceKey: source, level: 2, bounds: [0, 0, 15, 15], tiles: [key], columns: 1)
        if complete { try cache.save(manifest) }
        return manifest
    }

    func testTwoReadersAndActiveWriterSurviveQuotaPressure() throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        try write(a, root: root, world: world)
        var first = try WorldAtlasCache.readLease(root: root, source: a, world: world)
        XCTAssertNotNil(first)
        try write(b, root: root, world: world)
        var second = try WorldAtlasCache.readLease(root: root, source: b, world: world)
        XCTAssertNotNil(second)
        try withExtendedLifetime((first, second)) {
            let cache = try WorldAtlasCache(root: root, world: world, limit: quota, sourceKey: c)
            XCTAssertThrowsError(try cache.reserve(quota, at: root.appendingPathComponent("large.atlas")))
            XCTAssertThrowsError(try WorldAtlasCache(root: root, world: world, limit: quota, sourceKey: a))
            for source in [a, b] { XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(source).path)) }
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("use-" + c + ".lock").path))
        }
        first = nil
        second = nil
        try write(c, root: root, world: world)
        for source in [a, b] { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(source).path)) }
        XCTAssertEqual(try WorldAtlasCache.latest(root: root, world: world)?.sourceKey, c)
    }

    func testPartialReuseAndUnownedDirectoriesSurviveCleanup() throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let manifest = try write(a, root: root, world: world, complete: false)
        let store = try AtlasTileStore(directory: root, sourceKey: a, world: world)
        let file = store.file(try XCTUnwrap(manifest.tiles.first))
        let bytes = try Data(contentsOf: file)
        let modified = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        let cache = try WorldAtlasCache(root: root, world: world, limit: quota, sourceKey: a)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, modified)
        let foreign = root.appendingPathComponent(b)
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        let note = foreign.appendingPathComponent("notes.txt")
        try Data("Keep this file".utf8).write(to: note)
        try cache.save(manifest)
        XCTAssertEqual(try Data(contentsOf: note), Data("Keep this file".utf8))
    }

    func testQuotaEvictsUnusedWorldsWithoutRemovingTheActiveGeneration() throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let other = base.appendingPathComponent("other-world")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try write(a, root: root, world: world)
        try write(b, root: root, world: other)
        let cache = try WorldAtlasCache(root: root, world: world, limit: quota, sourceKey: c)
        try cache.reserve(quota - 4096, at: root.appendingPathComponent("large.atlas"))
        for source in [a, b] { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(source).path)) }
        XCTAssertNil(try WorldAtlasCache.latest(root: root, world: world))
        XCTAssertNil(try WorldAtlasCache.latest(root: root, world: other))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("use-" + c + ".lock").path))
    }

    func testImageBatchKeepsThePreviousGenerationUntilReplacementIsAccepted() async throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let manifest = try write(a, root: root, world: world)
        let images = WorldAtlasImages()
        let lease = Mutex<WorldAtlasCache.Lease?>(nil)
        let first = try await images.loadProgressively(manifest.tiles, root: root, source: a, world: world, retaining: nil) { _, value in
            lease.withLock { $0 = value }
        }
        XCTAssertEqual(Set(first.keys), Set(manifest.tiles))
        XCTAssertNotNil(lease.withLock { $0 })
        try write(b, root: root, world: world)
        try write(c, root: root, world: world)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(a).path))
        let replacement = try await images.loadProgressively(manifest.tiles, root: root, source: c, world: world, retaining: lease.withLock { $0 }) {
            _, value in
            lease.withLock { $0 = value }
        }
        XCTAssertEqual(Set(replacement.keys), Set(manifest.tiles))
        XCTAssertTrue(try XCTUnwrap(lease.withLock { $0 }).protects(root: root, source: c))
        try write(b, root: root, world: world)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(a).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(c).path))
        XCTAssertNotNil(lease.withLock { $0 })
    }

    @MainActor func testClearKeepsAnotherSessionsGenerationAndForeignEntries() async throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let manifest = try write(a, root: root, world: world)
        let script = base.appendingPathComponent("complete.py")
        let event = try JSONEncoder().encode(WorldAtlasEvent.completed(manifest)).base64EncodedString()
        try "#!/usr/bin/env python3\nimport base64\nprint('STRUCTURA_ATLAS '+base64.b64decode('\(event)').decode(),flush=True)\n".write(
            to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let request = WorldAtlasRequest(world: world, client: base.appendingPathComponent("client.jar"), cache: root)
        let first = WorldAtlasSession()
        let second = WorldAtlasSession()
        defer {
            first.retire()
            second.retire()
        }
        first.open(request, executable: script)
        await first.wait()
        second.open(request, executable: script)
        await second.wait()
        XCTAssertNil(first.failure)
        XCTAssertNil(second.failure)
        XCTAssertFalse(second.images.isEmpty)
        let retained = second.images.mapValues(\.id)
        let foreign = root.appendingPathComponent(b)
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        let note = foreign.appendingPathComponent("notes.txt")
        let contents = Data("Keep this file".utf8)
        try contents.write(to: note)
        let tile = root.appendingPathComponent(a).appendingPathComponent(try XCTUnwrap(manifest.tiles.first).name + ".atlas")
        let bytes = try Data(contentsOf: tile)
        first.clearCache()
        await first.wait()
        XCTAssertNil(first.failure)
        XCTAssertTrue(first.images.isEmpty)
        XCTAssertEqual(second.images.mapValues(\.id), retained)
        XCTAssertEqual(try Data(contentsOf: tile), bytes)
        XCTAssertEqual(try WorldAtlasCache.latest(root: root, world: world)?.sourceKey, a)
        second.pan(SIMD2(1, 0))
        await second.wait()
        XCTAssertNil(second.failure)
        XCTAssertEqual(second.images.mapValues(\.id), retained)
        second.retire()
        first.clearCache()
        await first.wait()
        XCTAssertNil(first.failure)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(a).path))
        XCTAssertNil(try WorldAtlasCache.latest(root: root, world: world))
        XCTAssertEqual(try Data(contentsOf: note), contents)
    }

    func testNewCacheBelowAnAliasedParentUsesTheSameRootAsItsEntries() throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let alias = base.appendingPathComponent("cache-parent-link")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        let requested = alias.appendingPathComponent("new-derived-cache")
        let cache = try WorldAtlasCache(root: requested, world: world, limit: 512 << 20, sourceKey: a)
        XCTAssertEqual(cache.root.path, requested.standardizedFileURL.resolvingSymlinksInPath().path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("new-derived-cache/\(a)/atlas.owner").path))
    }

    func testClearRefusesSymlinksBeforeRemovingAnyGeneration() throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let manifest = try write(a, root: root, world: world)
        let tile = root.appendingPathComponent(a).appendingPathComponent(try XCTUnwrap(manifest.tiles.first).name + ".atlas")
        let before = try Data(contentsOf: tile)
        let source = world.appendingPathComponent("keep.dat")
        let bytes = Data("Source data".utf8)
        try bytes.write(to: source)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: world)
        XCTAssertThrowsError(try WorldAtlasCache.clear(root: root, world: world))
        XCTAssertEqual(try Data(contentsOf: tile), before)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testWriterAndGenerationLeasesReleaseAfterEOFAndCrash() async throws {
        for crash in [false, true] {
            let (base, root, world) = try fixture()
            defer { try? FileManager.default.removeItem(at: base) }
            try write(a, root: root, world: world)
            let ready = base.appendingPathComponent("ready")
            let process = Process()
            let input = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [
                "python3", "-c",
                #"""
                import fcntl, pathlib, sys
                root, source, ready = sys.argv[1:]
                writer = open(pathlib.Path(root) / 'atlas.writer', 'r+b')
                fcntl.flock(writer, fcntl.LOCK_EX)
                reader = open(pathlib.Path(root) / ('use-' + source + '.lock'), 'r+b')
                fcntl.flock(reader, fcntl.LOCK_SH)
                pathlib.Path(ready).write_text('ready')
                sys.stdin.buffer.read()
                """#, root.path, a, ready.path,
            ]
            process.standardInput = input
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            defer {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                try? input.fileHandleForWriting.close()
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            while !FileManager.default.fileExists(atPath: ready.path), process.isRunning, ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: ready.path))
            XCTAssertThrowsError(try WorldAtlasCache(root: root, world: world, limit: quota, sourceKey: b))
            if crash { kill(process.processIdentifier, SIGKILL) } else { try input.fileHandleForWriting.close() }
            let exitDeadline = ProcessInfo.processInfo.systemUptime + 3
            while process.isRunning, ProcessInfo.processInfo.systemUptime < exitDeadline { try await Task.sleep(for: .milliseconds(10)) }
            guard !process.isRunning else {
                XCTFail("Atlas lease child \(process.processIdentifier) did not exit")
                kill(process.processIdentifier, SIGKILL)
                return
            }
            XCTAssertEqual(process.terminationReason, crash ? .uncaughtSignal : .exit)
            try write(b, root: root, world: world)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(a).path))
            XCTAssertEqual(try WorldAtlasCache.latest(root: root, world: world)?.sourceKey, b)
        }
    }

    func testCancellingMetadataLockWaitReleasesTheWriter() async throws {
        let (base, root, world) = try fixture()
        defer { try? FileManager.default.removeItem(at: base) }
        try write(a, root: root, world: world)
        let descriptor = Darwin.open(root.appendingPathComponent("atlas.owner").path, O_RDONLY)
        guard descriptor >= 0 else { return XCTFail("Cannot open the cache owner") }
        defer { Darwin.close(descriptor) }
        XCTAssertEqual(flock(descriptor, LOCK_SH), 0)
        let budget = quota
        let source = b
        let waiting = Task.detached { _ = try WorldAtlasCache(root: root, world: world, limit: budget, sourceKey: source) }
        defer { waiting.cancel() }
        let probe = Darwin.open(root.appendingPathComponent("atlas.writer").path, O_RDWR)
        guard probe >= 0 else { return XCTFail("Cannot inspect the cache writer") }
        defer { Darwin.close(probe) }
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        var blocked = false
        while ProcessInfo.processInfo.systemUptime < deadline {
            if flock(probe, LOCK_EX | LOCK_NB) != 0 {
                blocked = errno == EWOULDBLOCK
                break
            }
            XCTAssertEqual(flock(probe, LOCK_UN), 0)
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(blocked)
        waiting.cancel()
        do {
            try await waiting.value
            XCTFail("A cancelled cache lock wait completed")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertEqual(flock(descriptor, LOCK_UN), 0)
        XCTAssertNoThrow(try WorldAtlasCache(root: root, world: world, limit: budget, sourceKey: source))
    }
}
