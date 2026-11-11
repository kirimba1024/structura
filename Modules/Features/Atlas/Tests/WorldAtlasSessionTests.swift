import Assets
import Atlas
import AtlasCore
import Foundation
import Synchronization
import TestSupport
import XCTest

@MainActor final class WorldAtlasSessionTests: XCTestCase {
    func testProgressiveImagesPublishTheFirstTileAndCancellationStopsTheRemainingReads() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: world)
        }
        let request = WorldAtlasRequest(world: world, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"))
        let manifest = try await WorldAtlasWorker.build(request, materials: MaterialLibrary(textures: [], layers: [:]))
        let store = try AtlasTileStore(directory: request.cache, sourceKey: manifest.sourceKey, world: world)
        let keys = try (0..<3).map { try AtlasTileKey(x: $0, z: 0, level: manifest.level, side: manifest.side) }
        for key in keys { try store.write(AtlasTileAccumulator(key: key).finish(sourceKey: manifest.sourceKey, columns: 0)) }
        let images = WorldAtlasImages()
        let batches = Mutex<[Int]>([])
        let result = try await images.loadProgressively(keys, root: request.cache, source: manifest.sourceKey, world: world, retaining: nil) { batch, _ in
            batches.withLock { $0.append(batch.count) }
        }
        XCTAssertEqual(batches.withLock { $0 }, [1, 2])
        XCTAssertEqual(Set(result.keys), Set(keys))
        let cancelled = WorldAtlasImages()
        do {
            _ = try await cancelled.loadProgressively(keys, root: request.cache, source: manifest.sourceKey, world: world, retaining: nil) { _, _ in
                throw CancellationError()
            }
            XCTFail("The delivery cancellation must stop loading")
        } catch is CancellationError {}
        let retained = await cancelled.retainedBytes
        XCTAssertEqual(retained, try XCTUnwrap(result[keys[0]]).byteCount)
    }

    func testPanInsideReadyTilesDoesNotPublishOrReloadTheSameImages() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: world)
        }
        let request = WorldAtlasRequest(world: world, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"))
        let manifest = try await WorldAtlasWorker.build(request, materials: MaterialLibrary(textures: [], layers: [:]))
        let session = WorldAtlasSession()
        session.open(request, executable: try completeScript(manifest, root: root, finalOnly: true))
        await session.wait()
        XCTAssertNil(session.failure)
        XCTAssertFalse(session.images.isEmpty)
        let revision = session.imageRevision
        let ids = session.images.mapValues(\.id)
        for _ in 0..<100 {
            session.pan(.init(0.001, 0.001))
            await session.wait()
        }
        XCTAssertEqual(session.imageRevision, revision)
        XCTAssertEqual(session.images.mapValues(\.id), ids)
        session.pointFailure = "No saved surface is available at this coordinate"
        session.retire()
        XCTAssertNil(session.pointFailure)
        let retired = session.imageRevision
        session.retire()
        XCTAssertEqual(session.imageRevision, retired)
        await WorldAtlasProcess.waitUntilIdle()
    }

    func testProvisionalFootprintAllowsPointVerificationWithoutClaimingTerrainAndStopCancelsIt() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: world)
        }
        let footprint = try AtlasFootprint(catalog: AtlasCatalog.read(world: world, level: 2, side: 256))
        let event = try JSONEncoder().encode(WorldAtlasEvent.footprint(footprint)).base64EncodedString()
        let executable = root.appendingPathComponent("pending.py")
        try "#!/usr/bin/env python3\nimport base64,time\nprint('STRUCTURA_ATLAS '+base64.b64decode('\(event)').decode(),flush=True)\ntime.sleep(10)\n".write(
            to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let session = WorldAtlasSession()
        session.open(
            WorldAtlasRequest(world: world, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache")),
            executable: executable)
        for _ in 0..<100 {
            if session.footprint != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.footprint, footprint)
        XCTAssertNil(session.index)
        XCTAssertTrue(session.images.isEmpty)
        XCTAssertTrue(session.canNavigate)
        XCTAssertNotNil(session.point(at: .init(360, 240)))
        XCTAssertNil(session.surface(at: .init(360, 240)))
        let before = session.viewport
        session.pan(.init(20, 30))
        session.zoom(2)
        XCTAssertNotEqual(session.viewport, before)
        session.cancel()
        await WorldAtlasProcess.waitUntilIdle()
        XCTAssertEqual(session.footprint, footprint)
        XCTAssertFalse(session.canNavigate)
        session.retire()
        XCTAssertNil(session.footprint)
    }

    func testPublishedSameKeyTileReplacesItsCachedImage() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: world)
        }
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 128)
        let store = try AtlasTileStore(directory: root, sourceKey: "images", world: world)
        var accumulator = AtlasTileAccumulator(key: key)
        var surface = AtlasSurface()
        surface.colors = .init(repeating: .init(1, 0, 0, 1), count: 256)
        try accumulator.add(surface, at: .init(x: 0, z: 0))
        try store.write(accumulator.finish(sourceKey: "images", columns: 1))
        let images = WorldAtlasImages()
        let initial = try await images.load([key], root: root, source: "images", world: world)
        let first = try XCTUnwrap(initial[key])
        surface.colors = .init(repeating: .init(0, 1, 0, 1), count: 256)
        try accumulator.add(surface, at: .init(x: 1, z: 0))
        try store.write(accumulator.finish(sourceKey: "images", columns: 2))
        await images.invalidate(key, source: "images")
        let updated = try await images.load([key], root: root, source: "images", world: world)
        let second = try XCTUnwrap(updated[key])
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertNotEqual(second.rgba, first.rgba)
        XCTAssertEqual(second.known.filter { $0 > 0 }.count, 2 * 16)
    }

    func testRefiningOverviewKeepsIntermediateCoverageUntilRetirement() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = String(repeating: "a", count: 64)
        let index = WorldAtlasIndex(sourceKey: source, level: 2, side: 256, bounds: [0, 0, 63, 63], columns: 1, totalTiles: 1)
        func overview(step: Int, color: UInt8) throws -> AtlasOverview {
            let data = try JSONSerialization.data(withJSONObject: [
                "sourceKey": source, "origin": [0, 0], "step": step, "width": 1, "height": 1,
                "rgba": Data([color, 0, 0, 255]).base64EncodedString(), "knownSourceCells": 256,
            ])
            return try JSONDecoder().decode(AtlasOverview.self, from: data)
        }
        let coarse = try overview(step: 16, color: 40)
        let middle = try overview(step: 8, color: 80)
        let fine = try overview(step: 4, color: 120)
        let replacement = try overview(step: 8, color: 100)
        let events: [WorldAtlasEvent] = [.indexed(index), .overview(coarse), .overview(middle), .overview(fine), .overview(replacement)]
        var text = "#!/usr/bin/env python3\nimport base64,time\n"
        for event in events {
            let data = Data("STRUCTURA_ATLAS ".utf8) + (try JSONEncoder().encode(event))
            text += "print(base64.b64decode('" + data.base64EncodedString() + "').decode(),flush=True)\n"
        }
        text += "time.sleep(10)\n"
        let executable = root.appendingPathComponent("overview.py")
        try text.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let session = WorldAtlasSession()
        session.open(
            WorldAtlasRequest(
                world: root.appendingPathComponent("world"), client: root.appendingPathComponent("client.jar"),
                cache: root.appendingPathComponent("cache")), executable: executable)
        for _ in 0..<100 {
            if session.overviews.contains(replacement) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.overviews, [coarse, replacement, fine])
        XCTAssertEqual(session.overview, fine)
        XCTAssertTrue(session.canNavigate)
        XCTAssertNil(session.surface(at: .init(360, 240)))
        session.cancel()
        await WorldAtlasProcess.waitUntilIdle()
        XCTAssertEqual(session.overviews, [coarse, replacement, fine])
        session.retire()
        XCTAssertTrue(session.overviews.isEmpty)
        XCTAssertNil(session.overview)
    }

    func testRetinaRequestsFinerSavedTilesWithoutMovingTheViewport() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: world)
        }
        let request = WorldAtlasRequest(world: world, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"))
        let materials = MaterialLibrary(textures: [], layers: [:])
        let original = try await WorldAtlasWorker.build(request, materials: materials)
        let store = try AtlasTileStore(directory: request.cache, sourceKey: original.sourceKey, world: world)
        var tile = try XCTUnwrap(store.read(try XCTUnwrap(original.tiles.first)))
        var keys = [tile.key]
        for level in 3...4 {
            var accumulator = AtlasTileAccumulator(key: try AtlasTileKey(x: 0, z: 0, level: level, side: 256))
            try accumulator.add(tile)
            tile = accumulator.finish(sourceKey: original.sourceKey, columns: original.columns)
            try store.write(tile)
            keys.append(tile.key)
        }
        let manifest = WorldAtlasManifest(
            world: world, sourceFingerprint: original.sourceFingerprint, sourceKey: original.sourceKey,
            level: original.level, bounds: original.bounds, tiles: keys, columns: original.columns)
        let session = WorldAtlasSession()
        session.open(request, executable: try completeScript(manifest, root: root, finalOnly: true))
        await session.wait()
        session.viewport = WorldAtlasViewport(center: SIMD2(7.5, 7.5), blocksPerPoint: 16)
        let viewport = session.viewport
        session.resize(SIMD2(720, 480), displayScale: 1)
        await session.wait()
        XCTAssertEqual(Set(session.images.keys.map(\.level)), [4])
        session.resize(SIMD2(720, 480), displayScale: 2)
        await session.wait()
        XCTAssertEqual(Set(session.images.keys.map(\.level)), [3, 4])
        XCTAssertEqual(session.viewport, viewport)
        XCTAssertNil(session.failure)
        session.retire()
        await WorldAtlasProcess.waitUntilIdle()
    }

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
        let retainedView = session.viewport
        let retainedImages = session.images.mapValues(\.id)
        let retainedCreated = session.manifest?.created
        XCTAssertFalse(session.reopen(world: world.appendingPathComponent("other"), client: request.client, packs: request.packs))
        XCTAssertFalse(session.reopen(world: world, client: root.appendingPathComponent("other-client.jar"), packs: request.packs))
        XCTAssertFalse(session.reopen(world: world, client: request.client, packs: [root.appendingPathComponent("other-pack")]))
        XCTAssertTrue(session.reopen(world: world, client: request.client, packs: request.packs))
        let alias = root.appendingPathComponent("same-world")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: world)
        XCTAssertTrue(session.reopen(world: alias, client: request.client, packs: request.packs))
        XCTAssertFalse(session.running)
        XCTAssertEqual(session.viewport, retainedView)
        XCTAssertEqual(session.images.mapValues(\.id), retainedImages)
        XCTAssertEqual(session.manifest?.created, retainedCreated)
        session.retire()
        XCTAssertFalse(session.reopen(world: world, client: request.client, packs: request.packs))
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
