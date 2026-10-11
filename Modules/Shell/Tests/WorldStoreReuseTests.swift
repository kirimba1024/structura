import TestSupport
import Voxel
import Meshing
import MapsCore
import WorldModel
import Formats
import Assets
import Document
import WorldFiles
import Streaming
@testable import WorldModel
import XCTest
@testable import Shell

final class WorldStoreReuseTests: XCTestCase {
    func testTerrainReadsReuseTheColumnWithExternalEntities() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let address = ColumnAddress(x: 0,z: 0)
        let read = try await store.read(address)
        let complete = try XCTUnwrap(read)
        XCTAssertEqual(complete.entities.map(\.id),["minecraft:pig"])
        let before = await store.statistics()
        for _ in 0..<20 {
            let read = try await store.readTerrain(address)
            let terrain = try XCTUnwrap(read)
            XCTAssertEqual(terrain.sections,complete.sections)
            XCTAssertTrue(terrain.entities.isEmpty)
        }
        let after = await store.statistics()
        XCTAssertEqual(after.decodes,before.decodes)
        let final = try await store.read(address)
        let retained = try XCTUnwrap(final)
        XCTAssertEqual(retained.entities,complete.entities)
    }

    func testLoadingEntitiesPreservesDecodedTerrain() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let address = ColumnAddress(x: 0,z: 0)
        let first = try await store.readTerrain(address)
        let terrain = try XCTUnwrap(first)
        let before = await store.statistics()
        let final = try await store.read(address)
        let complete = try XCTUnwrap(final)
        XCTAssertEqual(complete.sections,terrain.sections)
        XCTAssertEqual(complete.entities.map(\.id),["minecraft:pig"])
        let after = await store.statistics()
        XCTAssertEqual(after.decodes,before.decodes)
    }

    func testRepeatedCartographyReusesDecodedColumnsWithoutNewReads() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let materials = MaterialLibrary(textures: [],layers: [:])
        let history = MapOverview(store: store,materials: materials)
        await store.configureCartography(materials: materials,history: history,view: DocumentView())
        let address = ColumnAddress(x: 0,z: 0)
        _ = try await store.inputs(address)
        let before = await store.statistics()
        let first = try await store.cartographyColumns([address])
        let decoded = await store.cartographyStatistics()
        XCTAssertEqual(first[address]?.entities.map(\.id),["minecraft:pig"])
        for _ in 0..<20 {
            let repeated = try await store.cartographyColumns([address])
            XCTAssertEqual(repeated[address]?.sections,first[address]?.sections)
            XCTAssertEqual(repeated[address]?.entities,first[address]?.entities)
        }
        let after = await store.statistics()
        let final = await store.cartographyStatistics()
        XCTAssertEqual(final.decodes,decoded.decodes)
        XCTAssertEqual(after.reads,before.reads)
        let cached = await store.cachedColumns([address])
        XCTAssertEqual(cached[address]?.entities,first[address]?.entities)
        await history.stop()
    }

    func testConcurrentFullAndTerrainReadsShareOneNumericDecode() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let address = ColumnAddress(x: 0,z: 0)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask {
                    let complete = index.isMultiple(of: 2)
                    let column: ChunkColumn?
                    if complete { column = try await store.read(address) }
                    else { column = try await store.readTerrain(address) }
                    XCTAssertEqual(column?.sections.count,1)
                    XCTAssertEqual(column?.entities.count,complete ? 1 : 0)
                }
            }
            try await group.waitForAll()
        }
        let statistics = await store.statistics()
        XCTAssertEqual(statistics.decodes,1)
    }

    func testMeasureWarmTerrainAndCartographyReuse() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let mapStore = WorldStore(world: world)
        let materials = MaterialLibrary(textures: [],layers: [:])
        let history = MapOverview(store: mapStore,materials: materials)
        await mapStore.configureCartography(materials: materials,history: history,view: DocumentView())
        let address = ColumnAddress(x: 0,z: 0)
        let original = try await store.read(address)
        _ = try await mapStore.inputs(address)
        _ = try await mapStore.cartographyColumns([address])
        let before = await store.statistics()
        let mapBefore = await mapStore.statistics()
        let decodedBefore = await mapStore.cartographyStatistics()
        var terrainMS: [Double] = []
        var cartographyMS: [Double] = []
        for _ in 0..<200 {
            var start = ProcessInfo.processInfo.systemUptime
            let terrain = try await store.readTerrain(address)
            terrainMS.append((ProcessInfo.processInfo.systemUptime-start)*1000)
            XCTAssertEqual(terrain?.sections,original?.sections)
            start = ProcessInfo.processInfo.systemUptime
            let columns = try await mapStore.cartographyColumns([address])
            cartographyMS.append((ProcessInfo.processInfo.systemUptime-start)*1000)
            XCTAssertEqual(columns[address]?.entities,original?.entities)
        }
        let after = await store.statistics()
        let mapAfter = await mapStore.statistics()
        let cartography = await mapStore.cartographyStatistics()
        #if DEBUG
        let configuration = "Debug"
        #else
        let configuration = "Release"
        #endif
        let report: [String: Any] = [
            "configuration":configuration,"terrain_ms":terrainMS,"cartography_ms":cartographyMS,
            "additional_reads":after.reads-before.reads+mapAfter.reads-mapBefore.reads,
            "additional_terrain_decodes":after.decodes-before.decodes,
            "additional_cartography_decodes":cartography.decodes-decodedBefore.decodes,
            "cache_bytes":after.bytes,"cartography_cache_bytes":mapAfter.bytes,
            "os":ProcessInfo.processInfo.operatingSystemVersionString
        ]
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("structura-world-store-reuse-\(configuration).json")
        try JSONSerialization.data(withJSONObject: report,options: [.prettyPrinted,.sortedKeys]).write(to: output)
        await history.stop()
    }

    private func worldWithEntities() throws -> URL {
        let world = try makeTestWorld()
        do {
            let entity: NBT = .compound([
                "id":.string("minecraft:pig"),
                "Pos":.list(type: 6,[.double(8),.double(17),.double(8)])
            ])
            let root: NBT = .compound([
                "DataVersion":.int(3955),"Position":.ints([0,0]),
                "Entities":.list(type: 10,[entity])
            ])
            try AnvilWriter.write([ColumnAddress(x: 0,z: 0):NBTWriter.encode(root)],to: world.appendingPathComponent("entities"))
            return world
        } catch {
            try? FileManager.default.removeItem(at: world)
            throw error
        }
    }
}
