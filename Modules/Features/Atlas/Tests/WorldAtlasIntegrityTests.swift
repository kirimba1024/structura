import Assets
import Atlas
import AtlasCore
import Foundation
import TestSupport
import WorldModel
import XCTest

final class WorldAtlasIntegrityTests: XCTestCase {
    func testFreshTemporaryCacheAliasIsAcceptedButEscapingParentSymlinkIsRejected() throws {
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        let world = try makeTestWorld()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: world)
        }
        let cache = try WorldAtlasCache(root: root, world: world, limit: 32 << 20)
        XCTAssertNoThrow(try cache.reserve(1, at: root.appendingPathComponent("new.atlas")))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: world)
        XCTAssertThrowsError(try cache.reserve(1, at: root.appendingPathComponent("escape/new.atlas")))
    }
    func testCacheClearRefusesToRemoveASelectedClientInsideTheCache() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let world = root.appendingPathComponent("world")
        let cache = root.appendingPathComponent("cache")
        _ = try WorldAtlasCache(root: cache, world: world, limit: 512 << 20)
        let client = cache.appendingPathComponent("client.jar")
        let original = Data([1, 2, 3])
        try original.write(to: client)
        let request = WorldAtlasRequest(world: world, client: client, cache: cache)
        do {
            try await WorldAtlasProcess.clearCache(request)
            XCTFail("The selected client was treated as a derived cache entry")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: client), original)
    }

    func testStorageRefusalAndSymlinkCannotReplaceAWorldFile() throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let before = try WorldAtlasSource.read(world: world)
        let key = try AtlasTileKey(x: 0, z: 0, level: 2, side: 256)
        let tile = AtlasTileAccumulator(key: key).finish(sourceKey: "test", columns: 0)
        let store = try AtlasTileStore(directory: root, sourceKey: "test", world: world, willWrite: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        XCTAssertThrowsError(try store.write(tile))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.file(key).path))
        try FileManager.default.createSymbolicLink(at: store.file(key), withDestinationURL: world.appendingPathComponent("region/r.0.0.mca"))
        XCTAssertThrowsError(try store.read(key))
        XCTAssertThrowsError(try store.write(tile))
        XCTAssertEqual(try WorldAtlasSource.read(world: world), before)
    }

    func testWorldChangedDuringPreparationCannotBecomeACompletedCache() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let request = WorldAtlasRequest(world: world, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"))
        let materials = MaterialLibrary(textures: [], layers: [:])
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let task = Task.detached {
            try await WorldAtlasWorker.build(request, materials: materials) { event in
                if case .tile = event, var data = try? Data(contentsOf: file) {
                    data[4096] ^= 1
                    try? data.write(to: file)
                }
            }
        }
        do {
            _ = try await task.value
            XCTFail("A changed source became verified atlas coverage")
        } catch { XCTAssertTrue(error.localizedDescription.contains("saved world changed"), error.localizedDescription) }
        XCTAssertNil(try WorldAtlasCache.latest(root: request.cache, world: world))
    }
}
