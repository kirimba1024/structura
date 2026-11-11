import Assets
import Document
import Formats
import Foundation
import MapsCore
import Meshing
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class WorldStoreReuseTests: XCTestCase {
    func testDocumentSourcesAgreeWithSaveConflictChecksAfterTerrainAndEntityChanges() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0, z: 0)
        let store = WorldStore(world: world)
        let reader = AnvilReader(world: world)
        let backing = DocumentPersistence.world(world)
        let initial = try await store.documentSource(address)
        var previous = try XCTUnwrap(initial)
        XCTAssertEqual(previous.digest, try backing.source(address)?.digest)
        XCTAssertEqual(previous.digest, try reader.documentDigest(address))
        try backing.checkSources([address: previous.digest])
        for folder in ["entities", "region"] {
            let source = try XCTUnwrap(reader.source(address, folder: folder))
            var decoder = NBTReader(try AnvilReader.payload(source))
            guard case .compound(var fields) = try decoder.read() else { throw WorldError.invalid("Expected fixture compound") }
            fields["foreign"] = .long(9_007_199_254_740_993)
            try AnvilWriter.write([address: NBTWriter.encode(.compound(fields))], to: world.appendingPathComponent(folder))
            XCTAssertThrowsError(try backing.checkSources([address: previous.digest])) { error in
                XCTAssertTrue(error.localizedDescription.contains("changed on disk"))
            }
            await store.refresh(backing, affected: [address])
            let replacement = try await store.documentSource(address)
            let current = try XCTUnwrap(replacement)
            XCTAssertNotEqual(current.digest, previous.digest)
            XCTAssertEqual(current.digest, try backing.source(address)?.digest)
            XCTAssertEqual(current.digest, try reader.documentDigest(address))
            XCTAssertEqual(current.column.sections, previous.column.sections)
            XCTAssertEqual(current.column.entities, previous.column.entities)
            try backing.checkSources([address: current.digest])
            previous = current
        }
    }

    func testDocumentSourceWithoutEntitiesAndAbsentTerrainKeepsItsSaveSemantics() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0, z: 0)
        let store = WorldStore(world: world)
        let reader = AnvilReader(world: world)
        let backing = DocumentPersistence.world(world)
        try AnvilWriter.write([:], to: world.appendingPathComponent("entities"), removing: [address])
        let source = try await store.documentSource(address)
        let terrain = try XCTUnwrap(source)
        XCTAssertTrue(terrain.column.entities.isEmpty)
        XCTAssertEqual(terrain.digest, try backing.source(address)?.digest)
        XCTAssertEqual(terrain.digest, try reader.documentDigest(address))
        try backing.checkSources([address: terrain.digest])
        try AnvilWriter.write([:], to: world.appendingPathComponent("region"), removing: [address])
        let entities: NBT = .compound([
            "DataVersion": .int(3955), "Position": .ints([0, 0]), "Entities": .list(type: 10, []),
        ])
        try AnvilWriter.write([address: NBTWriter.encode(entities)], to: world.appendingPathComponent("entities"))
        await store.refresh(backing, affected: [address])
        let absent = try await store.documentSource(address)
        XCTAssertNil(absent)
        XCTAssertNil(try backing.source(address))
        XCTAssertNil(try reader.documentDigest(address))
        XCTAssertNotNil(try reader.source(address, folder: "entities"))
    }

    func testColdColumnReadDoesNotPrepareSurfaceOrVolumeAndReusesDecodedEntities() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        let gate = DispatchSemaphore(value: 0)
        let occupied = expectation(description: "Surface workers occupied")
        occupied.expectedFulfillmentCount = MapOverview.surfacePreparationConcurrency
        let busy = Task {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<MapOverview.surfacePreparationConcurrency {
                    group.addTask {
                        try await history.compute.run {
                            occupied.fulfill()
                            gate.wait()
                        }
                    }
                }
                try await group.waitForAll()
            }
        }
        var released = false
        defer { if !released { for _ in 0..<MapOverview.surfacePreparationConcurrency { gate.signal() } } }
        await fulfillment(of: [occupied], timeout: 3)
        let delivered = expectation(description: "Cold column delivered independently of the surface")
        let address = ColumnAddress(x: 0, z: 0)
        let read = Task {
            let column = try await store.read(address)
            delivered.fulfill()
            return column
        }
        await fulfillment(of: [delivered], timeout: 3)
        let waiting = await history.statistics()
        let source = try await store.source(address)
        let volumes = await store.mapVolumes
        XCTAssertEqual(waiting.columns, 0)
        XCTAssertEqual(waiting.source.prepared, 0)
        XCTAssertGreaterThan(waiting.source.pendingBytes, 0)
        if let source { XCTAssertNil(volumes.volume(at: address, digest: source.digest)) }
        for _ in 0..<MapOverview.surfacePreparationConcurrency { gate.signal() }
        released = true
        try await busy.value
        let original = try await read.value
        await history.waitUntilIdle()
        let ready = await history.statistics()
        let cached = await store.cachedColumns([address])
        let statistics = await store.statistics()
        XCTAssertEqual(original?.entities.map(\.id), ["minecraft:pig"])
        XCTAssertEqual(cached[address]?.entities, original?.entities)
        XCTAssertEqual(ready.columns, 1)
        XCTAssertEqual(ready.source.prepared, 1)
        XCTAssertEqual(statistics.decodes, 1)
        if let source { XCTAssertNotNil(volumes.volume(at: address, digest: source.digest)) }
        await history.stop()
    }

    @MainActor func testLocalProjectionWaitsForDecodedReadinessAndRefreshesAfterItArrives() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        _ = try await store.inputs(address)
        var frame: MapFrame?
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frame = $0 }
        let geometry = MapGeometry(
            bounds: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)), projection: .north, mode: .projection, plane: 0, startsAtPlane: true)
        await map.update(geometry: geometry, view: DocumentView(), revision: 1)
        await map.waitUntilIdle()
        let waiting = await store.cartographyStatistics()
        XCTAssertEqual(waiting.decodes, 0)
        XCTAssertTrue(frame?.known?.allSatisfy { $0 == 0 } == true)
        _ = try await store.read(address)
        await map.update(geometry: geometry, view: DocumentView(), revision: 2)
        await map.waitUntilIdle()
        XCTAssertTrue(frame?.known?.allSatisfy { $0 == 255 } == true)
        XCTAssertTrue(frame?.depths?.allSatisfy { $0 >= 0 } == true)
        let ready = await store.cartographyStatistics()
        XCTAssertEqual(ready.decodes, 0)
        await map.finish()
        await history.stop()
    }

    func testConfiguringCartographyKeepsAlreadyDecodedExternalEntities() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        let original = try await store.read(address)
        let history = MapOverview(store: store, materials: MaterialLibrary(textures: [], layers: [:]))
        await store.configureCartography(materials: MaterialLibrary(textures: [], layers: [:]), history: history, view: DocumentView())
        let retained = await store.cachedColumns([address])
        XCTAssertEqual(retained[address]?.entities, original?.entities)
        XCTAssertEqual(retained[address]?.entities.map(\.id), ["minecraft:pig"])
        await history.stop()
    }

    func testCartographyReadinessChangesItsSignatureAndSurvivesDecodedVolumeEviction() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world, byteLimit: 0)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: store, materials: materials)
        let address = ColumnAddress(x: 0, z: 0)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        _ = try await store.inputs(address)
        let pending = await store.cartographySignature([address])
        let reads = await store.statistics()
        let columns = try await store.cartographyColumns([address])
        let ready = await store.cartographySignature([address])
        let fingerprints = await store.cartographyFingerprints([address])
        XCTAssertNotEqual(pending, ready)
        XCTAssertEqual(fingerprints[address], columns[address]?.fingerprint)
        let volumes = await store.mapVolumes
        volumes.invalidate(nil)
        let evicted = await store.cartographyFingerprints([address])
        let signature = await store.cartographySignature([address])
        XCTAssertEqual(evicted, fingerprints)
        XCTAssertEqual(signature, ready)
        let restored = try await store.cartographyColumns([address])
        let after = await store.statistics()
        XCTAssertEqual(restored[address], columns[address])
        XCTAssertEqual(after.reads, reads.reads)
        await history.stop()
    }

    func testTerrainReadsReuseTheColumnWithExternalEntities() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        let read = try await store.read(address)
        let complete = try XCTUnwrap(read)
        XCTAssertEqual(complete.entities.map(\.id), ["minecraft:pig"])
        let before = await store.statistics()
        for _ in 0..<20 {
            let read = try await store.readTerrain(address)
            let terrain = try XCTUnwrap(read)
            XCTAssertEqual(terrain.sections, complete.sections)
            XCTAssertTrue(terrain.entities.isEmpty)
        }
        let after = await store.statistics()
        XCTAssertEqual(after.decodes, before.decodes)
        let final = try await store.read(address)
        let retained = try XCTUnwrap(final)
        XCTAssertEqual(retained.entities, complete.entities)
    }

    func testLoadingEntitiesPreservesDecodedTerrain() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        let first = try await store.readTerrain(address)
        let terrain = try XCTUnwrap(first)
        let before = await store.statistics()
        let final = try await store.read(address)
        let complete = try XCTUnwrap(final)
        XCTAssertEqual(complete.sections, terrain.sections)
        XCTAssertEqual(complete.entities.map(\.id), ["minecraft:pig"])
        let after = await store.statistics()
        XCTAssertEqual(after.decodes, before.decodes)
    }

    func testRepeatedCartographyReusesDecodedColumnsWithoutNewReads() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        let address = ColumnAddress(x: 0, z: 0)
        _ = try await store.inputs(address)
        let before = await store.statistics()
        let first = try await store.cartographyColumns([address])
        let decoded = await store.cartographyStatistics()
        XCTAssertEqual(first[address]?.entities.map(\.id), ["minecraft:pig"])
        for _ in 0..<20 {
            let repeated = try await store.cartographyColumns([address])
            XCTAssertEqual(repeated[address]?.sections, first[address]?.sections)
            XCTAssertEqual(repeated[address]?.entities, first[address]?.entities)
        }
        let after = await store.statistics()
        let final = await store.cartographyStatistics()
        XCTAssertEqual(final.decodes, decoded.decodes)
        XCTAssertEqual(after.reads, before.reads)
        let cached = await store.cachedColumns([address])
        XCTAssertEqual(cached[address]?.entities, first[address]?.entities)
        await history.stop()
    }

    func testConcurrentFullAndTerrainReadsShareOneNumericDecode() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask {
                    let complete = index.isMultiple(of: 2)
                    let column: ChunkColumn?
                    if complete { column = try await store.read(address) } else { column = try await store.readTerrain(address) }
                    XCTAssertEqual(column?.sections.count, 1)
                    XCTAssertEqual(column?.entities.count, complete ? 1 : 0)
                }
            }
            try await group.waitForAll()
        }
        let statistics = await store.statistics()
        XCTAssertEqual(statistics.decodes, 1)
    }

    func testWarmTerrainAndCartographyReusePreservesDataWithoutDecodingAgain() async throws {
        let world = try worldWithEntities()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let mapStore = WorldStore(world: world)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: mapStore, materials: materials)
        await mapStore.configureCartography(materials: materials, history: history, view: DocumentView())
        let address = ColumnAddress(x: 0, z: 0)
        let loaded = try await store.read(address)
        let original = try XCTUnwrap(loaded)
        _ = try await mapStore.inputs(address)
        _ = try await mapStore.cartographyColumns([address])
        let before = await store.statistics()
        let mapBefore = await mapStore.statistics()
        let decodedBefore = await mapStore.cartographyStatistics()
        for _ in 0..<2 {
            let terrain = try await store.readTerrain(address)
            XCTAssertEqual(terrain?.sections, original.sections)
            let columns = try await mapStore.cartographyColumns([address])
            XCTAssertEqual(columns[address]?.entities, original.entities)
        }
        let after = await store.statistics()
        let mapAfter = await mapStore.statistics()
        let cartography = await mapStore.cartographyStatistics()
        XCTAssertEqual(after.reads, before.reads)
        XCTAssertEqual(after.decodes, before.decodes)
        XCTAssertEqual(mapAfter.reads, mapBefore.reads)
        XCTAssertEqual(cartography.decodes, decodedBefore.decodes)
        await history.stop()
    }

    private func worldWithEntities() throws -> URL {
        let world = try makeTestWorld()
        do {
            let entity: NBT = .compound([
                "id": .string("minecraft:pig"),
                "Pos": .list(type: 6, [.double(8), .double(17), .double(8)]),
            ])
            let root: NBT = .compound([
                "DataVersion": .int(3955), "Position": .ints([0, 0]),
                "Entities": .list(type: 10, [entity]),
            ])
            try AnvilWriter.write([ColumnAddress(x: 0, z: 0): NBTWriter.encode(root)], to: world.appendingPathComponent("entities"))
            return world
        } catch {
            try? FileManager.default.removeItem(at: world)
            throw error
        }
    }
}
