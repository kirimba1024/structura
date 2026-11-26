import Assets
import AtlasCore
import CryptoKit
import Formats
import Foundation
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class AtlasProgressTests: XCTestCase {
    private final class Publications: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [AtlasTileRecord] = []
        private var first: AtlasCore.AtlasTile?
        private let store: AtlasTileStore?
        init(store: AtlasTileStore? = nil) { self.store = store }
        func append(_ value: AtlasTileRecord) {
            lock.withLock {
                if values.isEmpty { first = try? store?.read(value.key) }
                values.append(value)
            }
        }
        var snapshot: [AtlasTileRecord] { lock.withLock { values } }
        var initialTile: AtlasCore.AtlasTile? { lock.withLock { first } }
    }

    func testFirstPartialTileCoversAllFourQuadrantsBeforeItsRemainingColumnsAndReusesTheFinalResult() async throws {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: cache)
        }
        let section: NBT = .compound([
            "Y": .byte(0), "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])])]),
        ])
        var columns: [ColumnAddress: Data] = [:]
        for z in 0..<16 {
            for x in 0..<16 {
                let address = ColumnAddress(x: x, z: z)
                columns[address] = try NBTWriter.encode(
                    .compound([
                        "DataVersion": .int(3955), "xPos": .int(Int32(x)), "zPos": .int(Int32(z)), "Status": .string("minecraft:full"),
                        "sections": .list(type: 10, [section]),
                    ]))
            }
        }
        try AnvilWriter.write(columns, to: world.appendingPathComponent("region"))
        let catalog = try AtlasCatalog.read(world: world, level: 2, side: 256)
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(180), 100, 50, 255] })], layers: ["stone": 0])
        let store = try AtlasTileStore(directory: cache, sourceKey: "spread", world: world)
        let publications = Publications(store: store)
        let result = try await AtlasBuilder.build(
            world: world, catalog: catalog, materials: materials, store: store, workers: 1, reuse: false, partialInterval: 1, published: publications.append)
        let first = try XCTUnwrap(publications.initialTile)
        XCTAssertEqual(first.columns, 16)
        XCTAssertEqual(first.knownSourceCells, 16 * 256)
        var quadrants = Set<Int>()
        for z in 0..<64 {
            for x in 0..<64 where first.known[x + z * first.key.side] > 0 {
                quadrants.insert((x >= 32 ? 1 : 0) + (z >= 32 ? 2 : 0))
            }
        }
        XCTAssertEqual(quadrants, [0, 1, 2, 3])
        let complete = try XCTUnwrap(store.read(first.key))
        XCTAssertEqual(complete.knownSourceCells, 256 * 256)
        try store.write(first)
        let repaired = try await AtlasBuilder.build(
            world: world, catalog: catalog, materials: materials, store: store, workers: 1, reuse: true, partialInterval: 1)
        XCTAssertEqual(repaired.tiles.reduce(0) { $0 + $1.decoded }, 256)
        XCTAssertFalse(repaired.tiles.contains(where: \.cached))
        XCTAssertEqual(try store.read(first.key)?.knownSourceCells, complete.knownSourceCells)
        let warm = try await AtlasBuilder.build(world: world, catalog: catalog, materials: materials, store: store, workers: 1, reuse: true, partialInterval: 1)
        XCTAssertTrue(warm.tiles.allSatisfy(\.cached))
        XCTAssertEqual(warm.tiles.reduce(0) { $0 + $1.decoded }, 0)
        XCTAssertEqual(warm.tiles.map(\.knownSourceCells), result.tiles.map(\.knownSourceCells))
        _ = try await AtlasBuilder.build(world: world, catalog: catalog, materials: materials, store: store, workers: 1, reuse: false)
        XCTAssertEqual(try store.read(first.key)?.rgba, complete.rgba)
        XCTAssertEqual(try store.read(first.key)?.known, complete.known)
        let focused = Publications(store: store)
        _ = try await AtlasBuilder.build(
            world: world, catalog: catalog, materials: materials, store: store, workers: 1, reuse: false, partialInterval: 1,
            published: focused.append, priority: { AtlasPriority { _ in 0 } }, focus: { SIMD2(128, 128) })
        let patch = try XCTUnwrap(focused.initialTile)
        let points = (0..<patch.known.count).filter { patch.known[$0] > 0 }
        let xs = points.map { $0 % patch.key.side }
        let zs = points.map { $0 / patch.key.side }
        XCTAssertEqual(patch.knownSourceCells, 16 * 256)
        XCTAssertLessThanOrEqual(try XCTUnwrap(xs.max()) - XCTUnwrap(xs.min()), 20)
        XCTAssertLessThanOrEqual(try XCTUnwrap(zs.max()) - XCTUnwrap(zs.min()), 20)
    }

    func testRealTerrainAppearsAcrossTheExtentBeforeAnyLargeTileCompletesAndMatchesTheFinalRaster() async throws {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: world)
            try? FileManager.default.removeItem(at: cache)
        }
        let section: NBT = .compound([
            "Y": .byte(0), "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])])]),
        ])
        var columns: [ColumnAddress: Data] = [:]
        for origin in [ColumnAddress(x: -128, z: -128), .init(x: 128, z: -128), .init(x: -128, z: 128), .init(x: 128, z: 128)] {
            for offset in 0..<17 {
                let address = ColumnAddress(x: origin.x + offset % 8, z: origin.z + offset / 8)
                columns[address] = try NBTWriter.encode(
                    .compound([
                        "DataVersion": .int(3955), "xPos": .int(Int32(address.x)), "zPos": .int(Int32(address.z)), "Status": .string("minecraft:full"),
                        "sections": .list(type: 10, [section]),
                    ]))
            }
        }
        try AnvilWriter.write(columns, to: world.appendingPathComponent("region"))
        let catalog = try AtlasCatalog.read(world: world, level: 2, side: 128)
        let coarse = try catalog.coarsened(to: 4)
        XCTAssertEqual(coarse.bounds, catalog.bounds)
        XCTAssertEqual(coarse.columns, catalog.columns)
        XCTAssertEqual(coarse.fingerprint, catalog.fingerprint)
        XCTAssertEqual(Set(coarse.jobs.flatMap(\.columns)), Set(catalog.jobs.flatMap(\.columns)))
        let footprint = try AtlasFootprint(catalog: catalog)
        XCTAssertLessThanOrEqual(footprint.density.count, 128 * 128)
        XCTAssertEqual(footprint.columns, 68)
        XCTAssertEqual(footprint.density.filter { $0 > 0 }.count, 8)
        let encoded = try JSONEncoder().encode(footprint)
        try JSONDecoder().decode(AtlasFootprint.self, from: encoded).validate()
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(180), 100, 50, 255] })], layers: ["stone": 0])
        let store = try AtlasTileStore(directory: cache, sourceKey: "progress", world: world)
        let publications = Publications()
        let before = try WorldFilesDigest.terrain(world)
        let result = try await AtlasBuilder.build(
            world: world, catalog: catalog, materials: materials, store: store, workers: 1, reuse: false, partialInterval: 1, published: publications.append)
        let first = Array(publications.snapshot.prefix(4))
        XCTAssertEqual(Set(first.map(\.key)).count, 4)
        XCTAssertTrue(first.allSatisfy { $0.columns == 16 && $0.knownSourceCells == 16 * 256 })
        XCTAssertEqual(result.tiles.reduce(0) { $0 + $1.columns }, 68)
        let hashes = try Dictionary(
            uniqueKeysWithValues: result.tiles.map { record in
                (record.key, SHA256.hash(data: try Data(contentsOf: store.file(record.key))))
            })
        _ = try await AtlasBuilder.build(world: world, catalog: catalog, materials: materials, store: store, workers: 1, reuse: false)
        for record in result.tiles { XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: store.file(record.key))), hashes[record.key]) }
        let firstKey = try XCTUnwrap(catalog.jobs.first?.key)
        let secondKey = try XCTUnwrap(catalog.jobs.last?.key)
        let target = Mutex((key: firstKey, revision: UInt64(0)))
        let redirected = Publications()
        _ = try await AtlasBuilder.build(
            world: world, catalog: catalog, materials: materials, store: store, workers: 1, reuse: false, partialInterval: 1,
            published: { record in
                redirected.append(record)
                if record.key == firstKey {
                    target.withLock { value in
                        guard value.key != secondKey else { return }
                        value = (secondKey, value.revision + 1)
                    }
                }
            },
            priority: {
                let view = target.withLock { $0 }
                return AtlasPriority(revision: view.revision) { view.key == $0 ? 0 : 1 }
            })
        XCTAssertEqual(Array(redirected.snapshot.prefix(2).map(\.key)), [firstKey, secondKey])
        XCTAssertEqual(redirected.snapshot.first?.columns, 16)
        XCTAssertEqual(try WorldFilesDigest.terrain(world), before)
    }
}

private enum WorldFilesDigest {
    static func terrain(_ world: URL) throws -> Data {
        let files = try FileManager.default.contentsOfDirectory(at: world.appendingPathComponent("region"), includingPropertiesForKeys: nil).sorted {
            $0.path < $1.path
        }
        var hash = SHA256()
        for file in files { hash.update(data: try Data(contentsOf: file)) }
        return Data(hash.finalize())
    }
}
