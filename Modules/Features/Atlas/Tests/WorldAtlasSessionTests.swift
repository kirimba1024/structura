import Assets
import Atlas
import AtlasCore
import Foundation
import TestSupport
import XCTest

@MainActor final class WorldAtlasSessionTests: XCTestCase {
    private func completeScript(_ manifest: WorldAtlasManifest, root: URL, finalOnly: Bool = false, delay: Double = 0) throws -> URL {
        let index = WorldAtlasIndex(
            sourceKey: manifest.sourceKey, level: manifest.level, bounds: manifest.bounds, columns: manifest.columns, totalTiles: manifest.tiles.count)
        let events: [WorldAtlasEvent] =
            finalOnly ? [.completed(manifest)] : [.indexed(index)] + manifest.tiles.map(WorldAtlasEvent.tile) + [.completed(manifest)]
        var text = "#!/usr/bin/env python3\nimport base64, time\n"
        for event in events {
            let data = Data("STRUCTURA_ATLAS ".utf8) + (try JSONEncoder().encode(event))
            text += "print(base64.b64decode('" + data.base64EncodedString() + "').decode(), flush=True)\n"
            if case .indexed = event { text += "time.sleep(\(delay))\n" }
        }
        let file = root.appendingPathComponent(UUID().uuidString + ".py")
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }

    func testReadyCoveragePanZoomAndRetirementKeepRequestsFresh() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let request = WorldAtlasRequest(world: world, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"))
        let material = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(180), 100, 50, 255] })], layers: ["stone": 0])
        let manifest = try await WorldAtlasWorker.build(request, materials: material)
        for file in try FileManager.default.contentsOfDirectory(at: request.cache, includingPropertiesForKeys: nil)
        where file.lastPathComponent.hasPrefix("world-") {
            try FileManager.default.removeItem(at: file)
        }
        let executable = try completeScript(manifest, root: root, finalOnly: true)
        let session = WorldAtlasSession()
        session.open(request, executable: executable)
        XCTAssertFalse(session.canNavigate)
        await session.wait()
        XCTAssertNil(session.failure)
        XCTAssertTrue(session.canNavigate)
        XCTAssertFalse(session.images.isEmpty)
        let before = session.viewport
        session.pan(SIMD2(13, -17))
        session.zoom(2)
        await session.wait()
        XCTAssertNotEqual(session.viewport, before)
        session.retire()
        XCTAssertFalse(session.canNavigate)
        XCTAssertTrue(session.images.isEmpty)
        XCTAssertNil(session.index)
        await WorldAtlasProcess.waitUntilIdle()
        XCTAssertTrue(session.images.isEmpty)
    }

    func testChangingWorldRejectsThePreviousWorkerAndItsCoverage() async throws {
        let first = try makeTestWorld()
        let second = try makeTestWorld(block: "minecraft:air")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
            try? FileManager.default.removeItem(at: root)
        }
        let a = WorldAtlasRequest(world: first, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"))
        let b = WorldAtlasRequest(world: second, client: a.client, cache: a.cache)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let old = try await WorldAtlasWorker.build(a, materials: materials)
        let current = try await WorldAtlasWorker.build(b, materials: materials)
        let session = WorldAtlasSession()
        let oldExecutable = try completeScript(old, root: root, delay: 2)
        session.open(a, executable: oldExecutable)
        for _ in 0..<100 {
            if session.index?.sourceKey == old.sourceKey { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.index?.sourceKey, old.sourceKey)
        session.open(b, executable: try completeScript(current, root: root))
        await session.wait()
        await WorldAtlasProcess.waitUntilIdle()
        XCTAssertEqual(session.manifest?.world, b.world)
        XCTAssertEqual(session.index?.sourceKey, current.sourceKey)
        XCTAssertTrue(session.canNavigate, session.status)
        XCTAssertTrue(session.images.values.allSatisfy { $0.surface(x: 0, z: 0) == nil })
        session.retire()
    }

    func testAnInterruptedOrFailedWorkerNeverMakesCachedCoverageNavigable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let request = WorldAtlasRequest(
            world: root.appendingPathComponent("world"), client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"))
        let session = WorldAtlasSession()
        session.open(request, executable: root.appendingPathComponent("missing"))
        await session.wait()
        XCTAssertNotNil(session.failure)
        XCTAssertFalse(session.canNavigate)
        session.cancel()
        XCTAssertFalse(session.canNavigate)
        XCTAssertNil(session.surface(at: SIMD2(360, 240)))
    }
}
