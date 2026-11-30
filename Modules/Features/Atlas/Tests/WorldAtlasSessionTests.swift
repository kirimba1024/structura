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

    func testFailedClearKeepsTheReadyOverviewAndSuccessfulRetryClearsIt() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: world)
        }
        let request = WorldAtlasRequest(
            world: world, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"), interactive: true)
        let events = Mutex<[WorldAtlasEvent]>([])
        let manifest = try await WorldAtlasWorker.build(request, materials: MaterialLibrary(textures: [], layers: [:])) { event in
            events.withLock { $0.append(event) }
        }
        let session = WorldAtlasSession()
        defer { session.retire() }
        session.open(request, executable: try workerScript(events.withLock { $0 }, root: root))
        await session.wait()
        XCTAssertNil(session.failure)
        XCTAssertTrue(session.canNavigate)
        session.zoom(0.5)
        session.pan(.init(4, -3))
        await session.wait()
        let viewport = session.viewport
        let index = try XCTUnwrap(session.index)
        let footprint = try XCTUnwrap(session.footprint)
        let overviews = session.overviews
        XCTAssertFalse(overviews.isEmpty)
        let images = session.images.mapValues(\.id)
        XCTAssertFalse(images.isEmpty)
        let revision = session.imageRevision
        let tile = request.cache.appendingPathComponent(manifest.sourceKey).appendingPathComponent(try XCTUnwrap(manifest.tiles.first).name + ".atlas")
        let bytes = try Data(contentsOf: tile)
        let link = request.cache.appendingPathComponent("foreign-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: world)
        var reported: [String] = []
        session.issue = { reported.append($0) }

        session.clearCache()
        XCTAssertTrue(session.clearingCache)
        XCTAssertFalse(session.canNavigate)
        XCTAssertEqual(session.images.mapValues(\.id), images)
        await session.wait()
        let failure = try XCTUnwrap(session.failure)
        XCTAssertTrue(failure.contains("symbolic link"), failure)
        XCTAssertEqual(session.status, failure)
        XCTAssertEqual(reported, [failure])
        XCTAssertFalse(session.clearingCache)
        XCTAssertTrue(session.canNavigate)
        XCTAssertEqual(session.viewport, viewport)
        XCTAssertEqual(session.index?.sourceKey, index.sourceKey)
        XCTAssertEqual(session.index?.bounds, index.bounds)
        XCTAssertEqual(session.footprint, footprint)
        XCTAssertEqual(session.overviews, overviews)
        XCTAssertEqual(session.manifest?.created, manifest.created)
        XCTAssertEqual(session.images.mapValues(\.id), images)
        XCTAssertEqual(session.imageRevision, revision)
        XCTAssertEqual(try Data(contentsOf: tile), bytes)
        session.resume()
        XCTAssertFalse(session.running)

        try FileManager.default.removeItem(at: link)
        try WorldAtlasCache.clear(root: request.cache, world: world)
        XCTAssertEqual(try Data(contentsOf: tile), bytes)
        session.clearCache()
        await session.wait()
        XCTAssertFalse(session.clearingCache)
        XCTAssertNil(session.failure)
        XCTAssertFalse(session.canNavigate)
        XCTAssertTrue(session.images.isEmpty)
        XCTAssertTrue(session.overviews.isEmpty)
        XCTAssertNil(session.index)
        XCTAssertNil(session.footprint)
        XCTAssertNil(session.manifest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tile.path))
        XCTAssertNil(try WorldAtlasCache.latest(root: request.cache, world: world))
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

    func testTileEventsUpdateAvailableLevelsAndReplaceImagesAcrossSources() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let world = root.appendingPathComponent("world")
        let request = WorldAtlasRequest(world: world, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"))
        let firstSource = String(repeating: "a", count: 64)
        let nextSource = String(repeating: "b", count: 64)
        let bounds = [0, 0, 2047, 1023]
        let firstIndex = WorldAtlasIndex(sourceKey: firstSource, level: 2, bounds: bounds, columns: 2, totalTiles: 2)
        let nextIndex = WorldAtlasIndex(sourceKey: nextSource, level: 2, bounds: bounds, columns: 1, totalTiles: 1)
        let first = try AtlasTileKey(x: 0, z: 0, level: 2, side: 256)
        let neighbor = try AtlasTileKey(x: 1, z: 0, level: 2, side: 256)
        let coarse = try AtlasTileKey(x: 0, z: 0, level: 3, side: 256)
        let next = WorldAtlasManifest(
            world: world, sourceFingerprint: nextSource, sourceKey: nextSource, level: 2, bounds: bounds, tiles: [neighbor], columns: 1)
        func store(for source: String) throws -> AtlasTileStore {
            _ = try WorldAtlasCache(root: request.cache, world: world, limit: request.quotaBytes, sourceKey: source)
            return try AtlasTileStore(directory: request.cache, sourceKey: source, world: world)
        }
        let firstStore = try store(for: firstSource)
        var accumulator = AtlasTileAccumulator(key: first)
        var surface = AtlasSurface()
        surface.colors = .init(repeating: .init(1, 0, 0, 1), count: 256)
        try accumulator.add(surface, at: .init(x: 0, z: 0))
        try firstStore.write(accumulator.finish(sourceKey: firstSource, columns: 1))
        try firstStore.write(AtlasTileAccumulator(key: neighbor).finish(sourceKey: firstSource, columns: 1))
        try firstStore.write(AtlasTileAccumulator(key: coarse).finish(sourceKey: firstSource, columns: 2))
        let moreTiles = root.appendingPathComponent("more-tiles")
        let replacement = root.appendingPathComponent("replacement")
        let removal = root.appendingPathComponent("removal")
        let sourceChange = root.appendingPathComponent("source-change")
        let completion = root.appendingPathComponent("completion")
        let events: [WorldAtlasEvent] = [
            .indexed(firstIndex), .tile(first), .tile(neighbor), .tile(coarse), .tile(first), .removed([coarse]), .indexed(nextIndex), .tile(neighbor),
            .completed(next),
        ]
        let executable = try workerScript(events, root: root, waitingBefore: [2: moreTiles, 4: replacement, 5: removal, 6: sourceChange, 8: completion])
        let session = WorldAtlasSession()
        defer { session.retire() }
        session.open(request, executable: executable)
        func waitForImages(_ ready: () -> Bool) async throws {
            for _ in 0..<200 {
                if ready() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTFail(session.status)
        }
        try await waitForImages { Set(session.images.keys) == [first] }
        let initial = try XCTUnwrap(session.images[first])
        try Data().write(to: moreTiles)
        try await waitForImages { Set(session.images.keys) == [first, neighbor, coarse] }
        let retained = try XCTUnwrap(session.images[neighbor]).id
        XCTAssertEqual(session.images[first]?.id, initial.id)
        surface.colors = .init(repeating: .init(0, 1, 0, 1), count: 256)
        try accumulator.add(surface, at: .init(x: 1, z: 0))
        try firstStore.write(accumulator.finish(sourceKey: firstSource, columns: 2))
        try Data().write(to: replacement)
        try await waitForImages { session.images[first].map { $0.id != initial.id } == true }
        let updated = try XCTUnwrap(session.images[first])
        XCTAssertNotEqual(updated.rgba, initial.rgba)
        XCTAssertEqual(updated.known.filter { $0 > 0 }.count, 2 * 16)
        XCTAssertEqual(session.images[neighbor]?.id, retained)

        try Data().write(to: removal)
        try await waitForImages { Set(session.images.keys) == [first, neighbor] }
        try store(for: nextSource).write(AtlasTileAccumulator(key: neighbor).finish(sourceKey: nextSource, columns: 1))
        try Data().write(to: sourceChange)
        try await waitForImages { Set(session.images.keys) == [neighbor] && session.images[neighbor]?.id != retained }
        XCTAssertEqual(session.index?.sourceKey, nextSource)
        XCTAssertNil(session.manifest)
        XCTAssertNil(session.failure)
        try Data().write(to: completion)
        await session.wait()
        XCTAssertEqual(session.manifest?.sourceKey, nextSource)
        XCTAssertEqual(Set(session.images.keys), [neighbor])
        await WorldAtlasProcess.waitUntilIdle()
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
        return try workerScript(events, root: root, delayAfterIndex: delay)
    }

    private func workerScript(
        _ events: [WorldAtlasEvent], root: URL, delayAfterIndex: Double = 0, waitingBefore: [Int: URL] = [:]
    ) throws -> URL {
        var text = "#!/usr/bin/env python3\nimport base64, os, time\n"
        for (number, event) in events.enumerated() {
            if let gate = waitingBefore[number] {
                let path = Data(gate.path.utf8).base64EncodedString()
                text += """
                    gate = base64.b64decode('\(path)').decode()
                    for _ in range(500):
                        if os.path.exists(gate): break
                        time.sleep(0.01)
                    else: raise TimeoutError(gate)

                    """
            }
            let data = Data("STRUCTURA_ATLAS ".utf8) + (try JSONEncoder().encode(event))
            text += "print(base64.b64decode('" + data.base64EncodedString() + "').decode(), flush=True)\n"
            if case .indexed = event, delayAfterIndex > 0 { text += "time.sleep(\(delayAfterIndex))\n" }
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
