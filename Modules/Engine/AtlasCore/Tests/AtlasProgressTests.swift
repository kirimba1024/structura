import Assets
import AtlasCore
import CryptoKit
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class AtlasProgressTests: XCTestCase {
    private final class Publications: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [AtlasTileRecord] = []
        func append(_ value: AtlasTileRecord) { lock.withLock { values.append(value) } }
        var snapshot: [AtlasTileRecord] { lock.withLock { values } }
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
