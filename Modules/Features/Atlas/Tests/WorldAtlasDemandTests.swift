import Assets
import Atlas
import AtlasCore
import Formats
import Foundation
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class WorldAtlasDemandTests: XCTestCase {
    func testInteractiveOverviewRefinesNewViewportsAndKeepsTheirTilesInTheWarmCache() async throws {
        let world = try makeTestWorld()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: root)
        }
        let original = try XCTUnwrap(AnvilReader(world: world).source(.init(x: 0, z: 0)))
        var reader = NBTReader(try AnvilReader.payload(original))
        guard case .compound(var chunk) = try reader.read() else { return XCTFail("Expected a chunk") }
        chunk["xPos"] = .int(64)
        try AnvilWriter.write([.init(x: 64, z: 0): NBTWriter.encode(.compound(chunk))], to: world.appendingPathComponent("region"))
        let before = try WorldAtlasSource.read(world: world)
        let request = WorldAtlasRequest(
            world: world, client: root.appendingPathComponent("client.jar"), cache: root.appendingPathComponent("cache"), interactive: true)
        let demand = WorldAtlasDemandSource()
        try demand.update(.init(viewport: .init(center: .init(8, 8), blocksPerPoint: 1), size: .init(64, 64), displayScale: 1))
        let events = Mutex<[WorldAtlasEvent]>([])
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let task = Task {
            try await WorldAtlasWorker.build(request, materials: materials, demand: demand) { event in events.withLock { $0.append(event) } }
        }
        defer {
            task.cancel()
            demand.close()
        }
        let near = try AtlasTileKey(x: 0, z: 0, level: 0, side: 256)
        let far = try AtlasTileKey(x: 4, z: 0, level: 0, side: 256)
        for _ in 0..<500 {
            if events.withLock({
                $0.contains {
                    if case .completed(let value) = $0 { return value.tiles.contains(near) }
                    return false
                }
            }) {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(
            events.withLock {
                $0.contains {
                    if case .completed(let value) = $0 { return value.tiles.contains(near) }
                    return false
                }
            })
        try demand.update(.init(viewport: .init(center: .init(1032, 8), blocksPerPoint: 1), size: .init(64, 64), displayScale: 2))
        for _ in 0..<500 {
            if events.withLock({
                $0.contains {
                    if case .completed(let value) = $0 { return value.tiles.contains(far) }
                    return false
                }
            }) {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        demand.close()
        let result = try await task.value
        let manifest = try XCTUnwrap(WorldAtlasCache.latest(root: request.cache, world: world))
        XCTAssertTrue(manifest.tiles.contains(near))
        XCTAssertTrue(manifest.tiles.contains(far))
        let store = try AtlasTileStore(directory: request.cache, sourceKey: result.sourceKey, world: world)
        XCTAssertEqual(try store.read(far)?.knownSourceCells, 256)
        XCTAssertEqual(try store.read(far)?.columns, 1)
        XCTAssertEqual(
            events.withLock {
                $0.filter {
                    if case .indexed = $0 { return true }
                    return false
                }.count
            }, 1)
        let warmEvents = Mutex<[WorldAtlasEvent]>([])
        _ = try await WorldAtlasWorker.build(
            WorldAtlasRequest(world: world, client: request.client, cache: request.cache), materials: materials
        ) { event in warmEvents.withLock { $0.append(event) } }
        XCTAssertTrue(
            warmEvents.withLock {
                $0.contains {
                    if case .cache(.compatible) = $0 { return true }
                    return false
                }
            })
        XCTAssertTrue(
            warmEvents.withLock {
                $0.contains {
                    if case .statistics(let value) = $0 { return value.decodedColumns == 0 && value.reusedTiles == 2 }
                    return false
                }
            })
        XCTAssertEqual(try WorldAtlasSource.read(world: world), before)
    }

    func testDemandBoundsTileCountAndRetinaResolution() throws {
        let viewport = WorldAtlasViewport(center: .init(-1000, -2000), blocksPerPoint: 4)
        let normal = WorldAtlasDemand(viewport: viewport, size: .init(720, 480), displayScale: 1)
        let retina = WorldAtlasDemand(viewport: viewport, size: .init(720, 480), displayScale: 2)
        try normal.validate()
        try retina.validate()
        XCTAssertEqual(normal.level, 2)
        XCTAssertEqual(retina.level, 1)
        XCTAssertLessThanOrEqual(retina.keys.count, 32)
        let huge = WorldAtlasDemand(viewport: .init(blocksPerPoint: 65536), size: .init(8000, 8000), displayScale: 2)
        try huge.validate()
        XCTAssertLessThanOrEqual(huge.keys.count, 32)
    }

    func testUnchangedBytesSurviveTimestampAndInodeChanges() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let before = try WorldAtlasSource.read(world: world)
        try Data(contentsOf: file).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 12)], ofItemAtPath: file.path)
        XCTAssertEqual(try WorldAtlasSource.read(world: world).fingerprint, before.fingerprint)
    }
}
