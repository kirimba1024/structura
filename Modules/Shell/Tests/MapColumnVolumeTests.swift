import Assets
import Document
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapColumnVolumeTests: XCTestCase {
    func testAllPaletteWidthsKeepEveryCellAndOmittedState() {
        for count in [1, 2, 3, 5, 17, 257, 4096] {
            let palette = (0..<count).map { $0 == count - 1 ? BlockState.omitted : BlockState(name: "mod:block_\($0)", properties: ["state": "\($0)"]) }
            let indices = (0..<4096).map { UInt16(($0 * 37) % count) }
            let page = SectionPage(y: -4, palette: palette, indices: indices)
            let column = ChunkColumn(address: .init(x: -42, z: 12), dataVersion: 3955, sections: [-4: page], sourceBytes: 1024, fingerprint: 123)
            let volume = MapColumnVolume(column)
            let restored = volume.column()
            XCTAssertEqual(restored.sections, column.sections)
            XCTAssertEqual(restored.address, column.address)
            XCTAssertEqual(restored.fingerprint, column.fingerprint)
            XCTAssertLessThanOrEqual(try! XCTUnwrap(volume.pages[-4]).indices.byteCount, 6144)
        }
    }

    func testVolumePreservesBlockDataAndEmbeddedEntities() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        var original = try XCTUnwrap(AnvilReader(world: world).read(.init(x: 0, z: 0)))
        let point = BlockPosition(x: 4, y: 0, z: 5)
        original.blockEntities = [.init(position: point, data: .compound(["id": .string("mod:machine"), "Unknown": .long(123_456_789)]))]
        original.entities = [.init(id: "minecraft:item", position: SIMD3(4.5, 2.2, 5.5), yaw: 45, data: .compound(["custom": .int(7)]))]
        let restored = MapColumnVolume(original).column()
        XCTAssertEqual(restored.blockEntities, original.blockEntities)
        XCTAssertEqual(restored.entities, original.entities)
        XCTAssertEqual(restored.biomes?.mapValues(\.palette), original.biomes?.mapValues(\.palette))
        XCTAssertEqual(restored.biomes?.mapValues(\.indices), original.biomes?.mapValues(\.indices))
    }

    func testSavedLightFailuresAndHeightmapSurviveMapRetentionWithoutInventingLight() throws {
        let address = ColumnAddress(x: 0, z: 0)
        let heights = (0..<256).map { $0 % 40 + 3 }
        var words = [UInt64](repeating: 0, count: 37)
        for (index, height) in heights.enumerated() { words[index / 7] |= UInt64(height) << (index % 7 * 9) }
        let root: NBT = .compound([
            "DataVersion": .int(3955), "xPos": .int(0), "zPos": .int(0), "yPos": .int(0),
            "Status": .string("minecraft:full"), "isLightOn": .byte(1), "Heightmaps": .compound(["MOTION_BLOCKING": .longs(words)]),
            "sections": .list(
                type: 10,
                [
                    .compound([
                        "Y": .byte(0), "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:end_stone")])])]),
                        "BlockLight": .bytes(Data(repeating: 0x33, count: 2048)),
                    ]),
                    .compound(["Y": .byte(1), "SkyLight": .bytes(Data([1]))]),
                ]),
        ])
        let original = try AnvilReader.column(root, address: address, sourceBytes: 17_000, fingerprint: 42)
        let volume = MapColumnVolume(original)
        let restored = volume.column()
        XCTAssertEqual(restored, original)
        XCTAssertEqual(restored.motionBlocking, heights)
        XCTAssertEqual(restored.savedLight(x: 8, y: 8, z: 8), 3)
        XCTAssertNil(restored.savedLight(x: 8, y: 16, z: 8))
        XCTAssertFalse(restored.lightIssues?.isEmpty ?? true)
        XCTAssertGreaterThanOrEqual(volume.byteCount, 2048 + heights.count * MemoryLayout<Int>.stride)
        let withoutSource = try AnvilReader.column(root, address: address, sourceBytes: 0, fingerprint: 42)
        XCTAssertEqual(volume.byteCount, MapColumnVolume(withoutSource).byteCount)
        var unknown = withoutSource
        unknown.light = nil
        unknown.lightIssues = nil
        XCTAssertNil(MapColumnVolume(unknown).column().savedLight(x: 8, y: 16, z: 8))
        unknown.light = [:]
        XCTAssertEqual(MapColumnVolume(unknown).column().savedLight(x: 8, y: 16, z: 8), 0)
    }

    func testCacheBudgetReplacementAndCenterDiscardStaleVolumes() {
        let address = ColumnAddress(x: 0, z: 0)
        let first = MapColumnVolume(ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0))
        let second = MapColumnVolume(ChunkColumn(address: address.offset(1, 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 1))
        let limit = first.byteCount + RecencyOrder<ColumnAddress>.entryBytes
        let cache = MapVolumeCache(byteLimit: limit)
        cache.remember(first, digest: Data([1]))
        XCTAssertNotNil(cache.volume(at: address, digest: Data([1])))
        XCTAssertNil(cache.volume(at: address, digest: Data([2])))
        cache.remember(second, digest: Data([2]))
        XCTAssertNil(cache.volume(at: address, digest: Data([1])))
        XCTAssertLessThanOrEqual(cache.statistics.bytes, limit)
        cache.setCenter(address.offset(100, 0))
        XCTAssertEqual(cache.statistics.entries, 0)
        cache.remember(first, digest: Data([1]))
        cache.invalidate([address])
        XCTAssertEqual(cache.statistics.bytes, 0)
    }

    func testCartographySurvivesTerrainEvictionWithoutAnvilDecodeAndRejectsOldSource() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world, byteLimit: 0)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        let address = ColumnAddress(x: 0, z: 0)
        let read = try await store.read(address)
        let original = try XCTUnwrap(read)
        await history.waitUntilIdle()
        let cached = await store.cachedColumns([address])
        XCTAssertTrue(cached.isEmpty)
        let before = await store.statistics()
        let volumes = await store.cartographyStatistics()
        for _ in 0..<3 {
            let columns = try await store.cartographyColumns([address])
            XCTAssertEqual(columns[address], original)
        }
        let after = await store.statistics()
        let final = await store.cartographyStatistics()
        XCTAssertEqual(before.reads, after.reads)
        XCTAssertEqual(volumes.decodes, final.decodes)
        let volumeStats = await store.cartographyVolumeStatistics()
        XCTAssertEqual(volumeStats.entries, 1)
        XCTAssertGreaterThanOrEqual(volumeStats.hits, 3)
        await store.refresh(DocumentPersistence.world(world), affected: [address])
        await store.acceptCartographyVolume(MapColumnVolume(original), terrain: Data([9]))
        let invalidated = await store.cartographyVolumeStatistics()
        XCTAssertEqual(invalidated.entries, 0)
        await history.stop()
    }

    func testConfiguringCartographyAfterTerrainReadCachesTheBase() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        let read = try await store.read(address)
        let receipt = try await store.source(address)
        let column = try XCTUnwrap(read)
        let source = try XCTUnwrap(receipt)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        await history.waitUntilIdle()
        let stats = await store.cartographyVolumeStatistics()
        XCTAssertEqual(stats.entries, 1)
        let volume = await store.mapVolumes.volume(at: address, digest: source.digest)
        XCTAssertEqual(volume?.column().sections, column.sections)
        await history.stop()
    }
}
