import Assets
import Concurrency
import Document
import Formats
import Foundation
import MapsCore
import Meshing
import Streaming
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class WorldStoreInvalidationTests: XCTestCase {
    private enum Invalidation { case refresh, cancel, move }
    private enum RecoveryRead: CaseIterable { case terrain, full, document }

    func testMalformedTerrainReceiptsRetryAfterRepairWithoutEvictingHealthyColumns() async throws {
        let address = ColumnAddress(x: 0, z: 0)
        let neighbor = ColumnAddress(x: 1, z: 0)
        for compression in [UInt8(2), UInt8(3)] {
            for mode in RecoveryRead.allCases {
                let world = try fourColumnWorld()
                defer { try? FileManager.default.removeItem(at: world) }
                let file = world.appendingPathComponent("region/r.0.0.mca")
                let original = try Data(contentsOf: file)
                let expectedColumn = try XCTUnwrap(try AnvilReader(world: world).read(address))
                try rewriteRecoveryPayload(Data([1, 0, 0]), compression: compression, in: file)
                let expected: NSError
                do {
                    _ = try AnvilReader(world: world).read(address)
                    XCTFail("Malformed fixture was readable")
                    continue
                } catch { expected = error as NSError }
                let scheduler = WorkScheduler()
                let io = WorkPool(name: "World reading", count: 1, scheduler: scheduler)
                let store = WorldStore(world: world, io: io)
                let healthy = try await store.read(neighbor)
                let healthyEntry = await store.entries[neighbor]
                let retained = try XCTUnwrap(healthyEntry)
                for _ in 0..<2 {
                    do {
                        _ = try await recoveryColumn(store, at: address, mode: mode)
                        XCTFail("Malformed terrain became readable or absent")
                    } catch {
                        XCTAssertEqual((error as NSError).domain, expected.domain)
                        XCTAssertEqual((error as NSError).code, expected.code)
                        XCTAssertEqual(error.localizedDescription, expected.localizedDescription)
                    }
                    let failed = await store.entries[address]
                    let kept = await store.entries[neighbor]
                    let stats = await store.statistics()
                    XCTAssertNil(failed)
                    XCTAssertEqual(kept?.terrain?.fingerprint, healthy?.fingerprint)
                    XCTAssertEqual(stats.bytes, retained.bytes)
                }
                let report = try await io.run { scheduler.report() }
                let reading = try XCTUnwrap(report.categories.first)
                XCTAssertEqual(reading.failed, 2)
                let reason = try XCTUnwrap(reading.failureReasons?.first)
                XCTAssertEqual(reason.count, 2)
                XCTAssertEqual(reason.domain, expected.domain)
                XCTAssertEqual(reason.code, expected.code)
                XCTAssertEqual(reason.message, expected.localizedDescription)
                try original.write(to: file)
                let repaired = try await recoveryColumn(store, at: address, mode: mode)
                XCTAssertEqual(repaired?.fingerprint, expectedColumn.fingerprint)
                let stable = try await store.read(neighbor)
                XCTAssertEqual(stable?.fingerprint, healthy?.fingerprint)
                let stats = await store.statistics()
                XCTAssertEqual(stats.reads, 4)
                XCTAssertEqual(stats.decodes, 4)
            }
        }
    }

    func testMalformedEntityReceiptRetriesWithItsTypedDataAfterRepair() async throws {
        let world = try fourColumnWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0, z: 0)
        let folder = world.appendingPathComponent("entities")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("r.0.0.mca")
        let entity: NBT = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
        let root: NBT = .compound(["DataVersion": .int(3955), "Position": .ints([0, 0]), "Entities": .list(type: 10, [entity])])
        try rewriteRecoveryPayload(try NBTWriter.encode(root), compression: 3, in: file)
        let original = try Data(contentsOf: file)
        try rewriteRecoveryPayload(Data([1, 0, 0]), compression: 3, in: file)
        let store = WorldStore(world: world)
        let terrain = try await store.readTerrain(address)
        for _ in 0..<2 {
            do {
                _ = try await store.read(address)
                XCTFail("Malformed entities became empty or readable")
            } catch { XCTAssertEqual(error.localizedDescription, "NBT root must be a compound") }
            let entry = await store.entries[address]
            XCTAssertNil(entry)
        }
        try original.write(to: file)
        let repaired = try await store.read(address)
        XCTAssertEqual(repaired?.fingerprint, terrain?.fingerprint)
        XCTAssertEqual(repaired?.entities.map(\.data), [entity])
    }

    func testUnfinishedGenerationKeepsItsReceiptWithoutRecordingAReadFailure() async throws {
        let world = try fourColumnWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0, z: 0)
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let original = try Data(contentsOf: file)
        let source = try XCTUnwrap(try AnvilReader(world: world).source(address))
        var reader = NBTReader(try AnvilReader.payload(source))
        guard case .compound(var root) = try reader.read() else { return XCTFail("Expected fixture compound") }
        root["Status"] = .string("minecraft:structure_starts")
        try rewriteRecoveryPayload(try NBTWriter.encode(.compound(root)), compression: 3, in: file)
        let scheduler = WorkScheduler()
        let io = WorkPool(name: "World reading", count: 1, scheduler: scheduler)
        let store = WorldStore(world: world, io: io)
        for _ in 0..<2 {
            do {
                _ = try await store.readTerrain(address)
                XCTFail("A partial chunk became readable")
            } catch WorldError.notGenerated {} catch { XCTFail("Unexpected error: \(error)") }
            let entry = await store.entries[address]
            XCTAssertNotNil(entry?.source)
        }
        let before = await store.statistics()
        XCTAssertEqual(before.reads, 1)
        let report = try await io.run { scheduler.report() }
        let reading = try XCTUnwrap(report.categories.first)
        XCTAssertEqual(reading.completed, 3)
        XCTAssertEqual(reading.failed, 0)
        XCTAssertEqual(reading.cancelled, 0)
        XCTAssertNil(reading.failureReasons)
        let terrain = TerrainProducts(world: world, materials: MaterialLibrary(textures: [], layers: [:]), store: store)
        let pendingTerrain = try await terrain.prepare(address)
        XCTAssertNil(pendingTerrain)
        try original.write(to: file)
        await store.refresh(DocumentPersistence.world(world), affected: [address])
        let repaired = try await store.readTerrain(address)
        XCTAssertNotNil(repaired)
    }

    func testMapDecodeFailureKeepsItsIssueAndRecoversWithFreshBytesWithoutAReadStorm() async throws {
        let world = try fourColumnWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0, z: 0)
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let original = try Data(contentsOf: file)
        try rewriteRecoveryPayload(Data([1, 0, 0]), compression: 3, in: file)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let store = WorldStore(world: world)
        let overview = MapOverview(store: store, materials: materials)
        let messages = Mutex([String]())
        await store.configureCartography(materials: materials, history: overview, view: DocumentView()) { issue in
            messages.withLock { $0.append(issue.description) }
        }
        _ = try await store.source(address)
        for _ in 0..<3 {
            let columns = try await store.cartographyColumns([address])
            XCTAssertTrue(columns.isEmpty)
        }
        let failed = await store.entries[address]
        let known = await store.knownCartographySources([address])
        let before = await store.statistics()
        let decoding = await store.cartographyStatistics()
        XCTAssertNil(failed)
        XCTAssertEqual(known, 0)
        XCTAssertEqual(before.reads, 1)
        XCTAssertEqual(decoding.decodes, 1)
        XCTAssertEqual(messages.withLock { $0.count }, 1)
        XCTAssertEqual(messages.withLock { $0.first?.contains("NBT root must be a compound") }, true)
        try original.write(to: file)
        _ = try await store.source(address)
        let repaired = try await store.cartographyColumns([address])
        XCTAssertEqual(repaired[address]?.address, address)
        XCTAssertEqual(messages.withLock { $0.count }, 1)
    }

    private func recoveryColumn(_ store: WorldStore, at address: ColumnAddress, mode: RecoveryRead) async throws -> ChunkColumn? {
        switch mode {
        case .terrain: try await store.readTerrain(address)
        case .full: try await store.read(address)
        case .document: try await store.documentSource(address)?.column
        }
    }

    private func rewriteRecoveryPayload(_ payload: Data, compression: UInt8, in file: URL) throws {
        var region = FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : Data(repeating: 0, count: 12_288)
        if region.prefix(4).allSatisfy({ $0 == 0 }) { region.replaceSubrange(0..<4, with: [0, 0, 2, 1]) }
        let sector = Int(region[0]) << 16 | Int(region[1]) << 8 | Int(region[2])
        let count = payload.count + 1
        var record = Data([
            UInt8(truncatingIfNeeded: count >> 24), UInt8(truncatingIfNeeded: count >> 16), UInt8(truncatingIfNeeded: count >> 8),
            UInt8(truncatingIfNeeded: count), compression,
        ])
        record.append(payload)
        guard record.count <= 4096, sector >= 2, sector * 4096 + record.count <= region.count else { throw WorldError.invalid("Invalid recovery fixture") }
        region.replaceSubrange((sector * 4096)..<(sector * 4096 + record.count), with: record)
        try region.write(to: file)
    }

    func testEntityRequestsAwaitAndShareThePendingTerrainRead() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Receipt handoff", count: 1)
        let store = WorldStore(world: world, io: pool)
        let gate = DispatchSemaphore(value: 0)
        let began = expectation(description: "Reader occupied")
        defer { gate.signal() }
        let busy = Task {
            try await pool.run {
                began.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [began], timeout: 3)
        let address = ColumnAddress(x: 0, z: 0)
        let terrain = Task { try await store.source(address) }
        try await waitForQueuedWork(pool, 2)
        XCTAssertEqual(pool.outstanding, 2)
        let readers = (0..<16).map { _ in Task { try await store.read(address) } }
        gate.signal()
        try await busy.value
        let source = try await terrain.value
        XCTAssertNotNil(source)
        for task in readers {
            let column = try await task.value
            XCTAssertEqual(column?.address, address)
        }
        let entry = await store.entries[address]
        let statistics = await store.statistics()
        XCTAssertTrue(entry?.entitiesLoaded == true)
        XCTAssertEqual(statistics.reads, 2)
    }

    func testTheNextSaveKeepsAPreviouslySavedColumnDecodedAndReady() async throws {
        let world = try fourColumnWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let backing = DocumentPersistence.world(world)
        let document = WorldDocument(
            world: world, persistence: backing,
            sourcesChanged: { await store.refresh($0, affected: $1) }
        ) { try await store.documentSource($0) }
        let first = BlockPosition(x: 1, y: 1, z: 1)
        let second = BlockPosition(x: 49, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(first, first), with: .air, id: UUID())
        _ = try await document.save()
        _ = try await store.read(first.column)
        _ = try await document.fill(BlockSelection(second, second), with: .air, id: UUID())
        _ = try await document.save()
        let before = await store.statistics()
        let retained = try await store.read(first.column)
        let after = await store.statistics()
        XCTAssertEqual(retained?.sections[0]?.state(1, 1, 1), .air)
        XCTAssertEqual(after.reads, before.reads)
        XCTAssertEqual(after.decodes, before.decodes)
        let change = try await document.undo(id: UUID())
        XCTAssertFalse(change.affected.contains(first.column))
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: world).read(first.column)?.sections[0]?.state(1, 1, 1), .air)
        XCTAssertEqual(try AnvilReader(world: world).read(second.column)?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
    }

    func testSavePreservesUnrelatedPendingSources() async throws {
        let world = try fourColumnWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Save during reads", count: 1)
        let store = WorldStore(world: world, io: pool)
        let document = WorldDocument(
            world: world, persistence: DocumentPersistence.world(world),
            sourcesChanged: { await store.refresh($0, affected: $1) }
        ) { try await store.documentSource($0) }
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        _ = try await document.fill(BlockSelection(point, point), with: glass, id: UUID())
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForQueuedWork(pool, 1)
        let tasks = (0..<4).map { x in Task { try await store.source(.init(x: x, z: 0)) } }
        try await waitForQueuedWork(pool, 4)
        _ = try await document.save()
        gate.signal()
        try await busy.value
        let original = try await tasks[0].value
        XCTAssertNotNil(original)
        do {
            _ = try await tasks[1].value
            XCTFail("The neighbor source was replaced by Save")
        } catch is CancellationError {}
        for task in tasks.dropFirst(2) {
            let source = try await task.value
            XCTAssertNotNil(source)
        }
        let saved = try await store.read(point.column)
        XCTAssertEqual(saved?.sections[0]?.state(1, 1, 1), glass)
        let retained = await store.statistics()
        for x in 2..<4 { _ = try await store.source(.init(x: x, z: 0)) }
        let statistics = await store.statistics()
        XCTAssertEqual(statistics.reads, retained.reads)
    }

    func testLocalRefreshRejectsOldDecodeAndKeepsUnrelatedDecodes() async throws {
        let world = try fourColumnWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Save during decoding", count: 1)
        let store = WorldStore(world: world, io: pool)
        for x in 0..<4 { _ = try await store.source(.init(x: x, z: 0)) }
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForQueuedWork(pool, 1)
        let tasks = (0..<4).map { x in Task { try await store.readTerrain(.init(x: x, z: 0)) } }
        try await waitForQueuedWork(pool, 5)
        let address = ColumnAddress(x: 0, z: 0)
        let source = try XCTUnwrap(AnvilReader(world: world).source(address))
        var reader = NBTReader(try AnvilReader.payload(source))
        guard case .compound(var root) = try reader.read() else { throw WorldError.invalid("Expected fixture compound") }
        root["sections"] = .list(
            type: 10,
            [
                .compound([
                    "Y": .byte(0),
                    "block_states": .compound([
                        "palette": .list(type: 10, [.compound(["Name": .string("minecraft:glass")])])
                    ]),
                ])
            ])
        try AnvilWriter.write([address: NBTWriter.encode(.compound(root))], to: world.appendingPathComponent("region"))
        await store.refresh(DocumentPersistence.world(world), affected: [address])
        let replacement = Task { try await store.readTerrain(address) }
        gate.signal()
        try await busy.value
        do {
            _ = try await tasks[0].value
            XCTFail("Old decode returned after refresh")
        } catch is CancellationError {}
        for task in tasks.dropFirst() {
            let column = try await task.value
            XCTAssertEqual(column?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        }
        let saved = try await replacement.value
        XCTAssertEqual(saved?.sections[0]?.state(1, 1, 1).name, "minecraft:glass")
        let repeated = try await store.readTerrain(address)
        XCTAssertEqual(repeated?.sections, saved?.sections)
        let statistics = await store.statistics()
        XCTAssertEqual(statistics.reads, 5)
        XCTAssertEqual(statistics.decodes, 5)
    }

    func testFullRefreshStillRejectsEveryPendingColumn() async throws {
        for decoding in [false, true] {
            let world = try fourColumnWorld()
            defer { try? FileManager.default.removeItem(at: world) }
            let pool = WorkPool(name: "Full refresh", count: 1)
            let store = WorldStore(world: world, io: pool)
            if decoding { for x in 0..<4 { _ = try await store.source(.init(x: x, z: 0)) } }
            let gate = DispatchSemaphore(value: 0)
            defer { gate.signal() }
            let busy = Task { try await pool.run { gate.wait() } }
            try await waitForQueuedWork(pool, 1)
            let tasks = (0..<4).map { x in
                Task {
                    if decoding { return try await store.readTerrain(.init(x: x, z: 0))?.address }
                    return try await store.source(.init(x: x, z: 0)).map { _ in ColumnAddress(x: x, z: 0) }
                }
            }
            try await waitForQueuedWork(pool, 5)
            await store.refresh(DocumentPersistence.world(world))
            gate.signal()
            try await busy.value
            for task in tasks {
                do {
                    _ = try await task.value
                    XCTFail("Old document returned a column")
                } catch is CancellationError {}
            }
            let cached = await store.cachedColumns((0..<4).map { .init(x: $0, z: 0) })
            XCTAssertTrue(cached.isEmpty)
        }
    }

    func testLocalRefreshRejectsTerrainInputsWaitingForUnrelatedNeighbor() async throws {
        try await verifyNeighborhoodInvalidation(decoding: false)
    }

    func testLocalRefreshRejectsNeighborhoodAfterItsCenterWasDecoded() async throws {
        try await verifyNeighborhoodInvalidation(decoding: true)
    }

    private func verifyNeighborhoodInvalidation(decoding: Bool) async throws {
        let world = try fourColumnWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Neighborhood handoff", count: 1)
        let store = WorldStore(world: world, io: pool)
        let address = ColumnAddress(x: 0, z: 0)
        _ = try await store.read(address)
        if decoding { _ = try await store.inputs(address) }
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForQueuedWork(pool, 1)
        let pending = Task<ColumnAddress?, Error> {
            if decoding { return try await store.neighborhood(address).0?.address }
            return try await store.inputs(address)?.address
        }
        try await waitForQueuedWork(pool, 2)
        await store.refresh(DocumentPersistence.world(world), affected: [address])
        gate.signal()
        try await busy.value
        do {
            _ = try await pending.value
            XCTFail("Old center returned while its neighbor was pending")
        } catch is CancellationError {}
        let replacement = try await store.readTerrain(address)
        XCTAssertEqual(replacement?.address, address)
    }

    func testRefreshDuringTerrainCacheLookupRejectsOnlyTheChangedNeighborhood() async throws {
        for cacheHit in [false, true] {
            let world = try fourColumnWorld()
            defer { try? FileManager.default.removeItem(at: world) }
            let lookup = WorkPool(name: "Terrain cache lookup", count: 1)
            let cache = TerrainCache(directory: world.appendingPathComponent("terrain-cache"), memoryLimit: 0, io: lookup)
            let store = WorldStore(world: world)
            let texture = TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))
            let materials = MaterialLibrary(textures: [texture], layers: ["stone": 0])
            let products = TerrainProducts(world: world, materials: materials, cache: cache, store: store)
            let center = ColumnAddress(x: 0, z: 0)
            let neighbor = center.offset(1, 0)
            let unrelated = center.offset(3, 0)
            if cacheHit {
                let prepared = try await products.prepare(center)
                XCTAssertNotNil(prepared)
                await cache.flush()
            }

            let before = await cache.statistics()
            let gate = DispatchSemaphore(value: 0)
            defer { gate.signal() }
            let busy = Task { try await lookup.run { gate.wait() } }
            try await waitForQueuedWork(lookup, 1)
            let stale = Task { try await products.prepare(center) }
            let kept = Task { try await products.prepare(unrelated) }
            try await waitForQueuedWork(lookup, 3)

            let source = try XCTUnwrap(AnvilReader(world: world).source(neighbor))
            var reader = NBTReader(try AnvilReader.payload(source))
            guard case .compound(var root) = try reader.read() else { throw WorldError.invalid("Expected fixture compound") }
            root["sections"] = .list(
                type: 10,
                [
                    .compound([
                        "Y": .byte(0),
                        "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:glass")])])]),
                    ])
                ])
            try AnvilWriter.write([neighbor: NBTWriter.encode(.compound(root))], to: world.appendingPathComponent("region"))
            await store.refresh(DocumentPersistence.world(world), affected: [neighbor])
            gate.signal()
            try await busy.value
            do {
                _ = try await stale.value
                XCTFail("A terrain packet based on the old neighbor must be rejected")
            } catch is CancellationError {}
            let keptPacket = try await kept.value
            XCTAssertEqual(keptPacket?.packet.address, unrelated)
            let after = await cache.statistics()
            XCTAssertEqual(after.diskHits - before.diskHits, cacheHit ? 1 : 0)
            let fresh = try await store.neighborhood(center)
            XCTAssertEqual(fresh.1[neighbor]?.sections[0]?.state(1, 1, 1).name, "minecraft:glass")
            let prepared = try await products.prepare(center)
            XCTAssertEqual(prepared?.packet.address, center)
            XCTAssertEqual(prepared?.reused, false)
            await products.finish()
        }
    }

    func testLocalRefreshKeepsUnrelatedQueuedCartography() async throws {
        let world = try fourColumnWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Unrelated map decoding", count: 1)
        let store = WorldStore(world: world, mapIO: pool)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: store, materials: MaterialLibrary(textures: [], layers: [:]))
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        for x in 0..<4 { _ = try await store.inputs(.init(x: x, z: 0)) }
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForQueuedWork(pool, 1)
        let addresses = (1..<4).map { ColumnAddress(x: $0, z: 0) }
        let pending = Task { try await store.cartographyColumns(addresses) }
        try await waitForQueuedWork(pool, 2)
        await store.refresh(DocumentPersistence.world(world), affected: [.init(x: 0, z: 0)])
        gate.signal()
        try await busy.value
        let columns = try await pending.value
        XCTAssertEqual(Set(columns.keys), Set(addresses))
        let cached = await store.cachedColumns(addresses)
        XCTAssertEqual(Set(cached.keys), Set(addresses))
        await history.stop()
    }

    func testRefreshRejectsOldCatalogAndAllowsItsReplacement() async throws {
        let world = try fourColumnWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Catalog refresh", count: 1)
        let store = WorldStore(world: world, io: pool)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForQueuedWork(pool, 1)
        let pending = Task { try await store.mapCatalog() }
        try await waitForQueuedWork(pool, 2)
        await store.refresh(DocumentPersistence.world(world), affected: [.init(x: 0, z: 0)])
        let replacement = Task { try await store.mapCatalog() }
        gate.signal()
        try await busy.value
        do {
            _ = try await pending.value
            XCTFail("Old catalog returned after refresh")
        } catch is CancellationError {}
        let catalog = try await replacement.value
        XCTAssertEqual(Set(catalog.keys), Set((0..<4).map { ColumnAddress(x: $0, z: 0) }))
        let repeated = try await store.mapCatalog()
        XCTAssertEqual(catalog, repeated)
    }

    func testLocalRefreshRejectsChangedTilesThroughoutQueuedMapUpdate() async throws {
        let world = try fourColumnWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Queued map update", count: 1)
        let store = WorldStore(world: world, io: pool)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: store, materials: MaterialLibrary(textures: [], layers: [:]))
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        let addresses = (0..<4).map { ColumnAddress(x: $0, z: 0) }
        for address in addresses { _ = try await store.readTerrain(address) }
        await history.waitUntilIdle()
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let change = try await document.fill(BlockSelection(.init(x: 0, y: 15, z: 0), .init(x: 63, y: 15, z: 15)), with: .air, id: UUID())
        await history.waitUntilIdle()
        let compute = await history.compute
        let concurrency = MapOverview.surfacePreparationConcurrency
        let gate = DispatchSemaphore(value: 0)
        defer { for _ in 0..<concurrency { gate.signal() } }
        let began = expectation(description: "Surface workers occupied")
        began.expectedFulfillmentCount = concurrency
        let busy = Task {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<concurrency {
                    group.addTask {
                        try await compute.run {
                            began.fulfill()
                            gate.wait()
                        }
                    }
                }
                try await group.waitForAll()
            }
        }
        await fulfillment(of: [began], timeout: 3)
        await store.updateCartography(view: change.view, affected: Set(addresses))
        try await waitForQueuedWork(compute, concurrency + 1)
        await store.refresh(DocumentPersistence.world(world), affected: Set(addresses.dropFirst()))
        for _ in 0..<concurrency { gate.signal() }
        try await busy.value
        await history.waitUntilIdle()
        let tiles = await history.historyTiles
        XCTAssertEqual(tiles[addresses[0]]?.tile.heights?[17], 14)
        for address in addresses.dropFirst() { XCTAssertEqual(tiles[address]?.tile.heights?[17], 15) }
        let cached = await store.cachedColumns(addresses)
        XCTAssertEqual(Set(cached.keys), [addresses[0]])
        await history.stop()
    }

    private func fourColumnWorld() throws -> URL {
        let world = try makeTestWorld()
        do {
            let source = try XCTUnwrap(AnvilReader(world: world).source(.init(x: 0, z: 0)))
            var reader = NBTReader(try AnvilReader.payload(source))
            guard case .compound(let original) = try reader.read() else { throw WorldError.invalid("Expected fixture compound") }
            let columns = try Dictionary(
                uniqueKeysWithValues: (1..<4).map { x in
                    var root = original
                    root["xPos"] = .int(Int32(x))
                    return (ColumnAddress(x: x, z: 0), try NBTWriter.encode(.compound(root)))
                })
            try AnvilWriter.write(columns, to: world.appendingPathComponent("region"))
            return world
        } catch {
            try? FileManager.default.removeItem(at: world)
            throw error
        }
    }

    func testBatchRetentionKeepsRecentColumnsAndExactBudgetAfterReplacement() async throws {
        let page = SectionPage(y: 0, palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 4096))
        func entry(_ index: Int, sections: [Int: SectionPage]) -> WorldStoreEntry {
            var entry = WorldStoreEntry(source: nil, entities: nil, entitiesLoaded: true, touched: UInt64(index))
            entry.terrain = ChunkColumn(address: .init(x: index, z: 0), dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: UInt32(index))
            return entry
        }
        let limit = entry(0, sections: [0: page]).bytes * 2
        let store = WorldStore(world: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), byteLimit: limit)
        let values = Dictionary(uniqueKeysWithValues: (0..<6).map { (ColumnAddress(x: $0, z: 0), entry($0, sections: [0: page])) })
        await store.retain(values)
        let first = await store.entries
        let firstStats = await store.statistics()
        XCTAssertEqual(Set(first.keys), [ColumnAddress(x: 4, z: 0), ColumnAddress(x: 5, z: 0)])
        XCTAssertEqual(firstStats.bytes, first.values.reduce(0) { $0 + $1.bytes })
        XCTAssertLessThanOrEqual(firstStats.bytes, limit)
        await store.retain([ColumnAddress(x: 5, z: 0): entry(5, sections: [:]), ColumnAddress(x: 6, z: 0): entry(6, sections: [0: page])])
        let second = await store.entries
        let secondStats = await store.statistics()
        XCTAssertEqual(Set(second.keys), [ColumnAddress(x: 5, z: 0), ColumnAddress(x: 6, z: 0)])
        XCTAssertEqual(secondStats.bytes, second.values.reduce(0) { $0 + $1.bytes })
        XCTAssertLessThanOrEqual(secondStats.bytes, limit)
    }

    @MainActor func testUnfinishedAndCorruptChunksDoNotHideReadyTerrainOrAbortCartography() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let unfinished = ColumnAddress(x: 1, z: 0)
        let broken = ColumnAddress(x: 2, z: 0)
        let data = try NBTWriter.encode(.compound(["DataVersion": .int(3955), "xPos": .int(1), "zPos": .int(0), "Status": .string("minecraft:carvers")]))
        try AnvilWriter.write([unfinished: data, broken: Data([255])], to: world.appendingPathComponent("region"))
        let store = WorldStore(world: world)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        let ready = ColumnAddress(x: 0, z: 0)
        let (column, neighbors) = try await store.neighborhood(ready)
        XCTAssertEqual(column?.address, ready)
        XCTAssertNil(neighbors[unfinished])
        _ = try await store.source(broken)
        let columns = try await store.cartographyColumns([ready, unfinished, broken])
        XCTAssertEqual(Set(columns.keys), [ready])
        let decodes = await store.cartographyStatistics().decodes
        _ = try await store.cartographyColumns([ready, unfinished, broken])
        let repeated = await store.cartographyStatistics().decodes
        XCTAssertEqual(decodes, repeated)
        var frames: [MapFrame] = []
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frames.append($0) }
        let geometry = MapGeometry(
            bounds: BlockSelection(.init(x: 0, y: 0, z: 0), .init(x: 47, y: 15, z: 15)),
            projection: .north, mode: .projection, plane: 0)
        await map.update(geometry: geometry, view: DocumentView(), revision: 1)
        await map.waitUntilIdle()
        let frame = try XCTUnwrap(frames.last)
        XCTAssertTrue(frame.isComplete)
        XCTAssertTrue(frame.depths?.contains(where: { $0 >= 0 }) == true)
        XCTAssertTrue(frame.known?.contains(0) == true)
        await map.finish()
        await history.stop()
    }

    func testRefreshPreventsQueuedCartographyFromRepopulatingTheCache() async throws {
        try await verifyDiscardedCartography(.refresh)
    }

    func testCancelledCartographyCannotPopulateTheCache() async throws {
        try await verifyDiscardedCartography(.cancel)
    }

    func testMovingTheLocalRadiusRejectsLateCartography() async throws {
        try await verifyDiscardedCartography(.move)
    }

    private func verifyDiscardedCartography(_ invalidation: Invalidation) async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let pool = WorkPool(name: "Cartography publication test", count: 1)
        let store = WorldStore(world: world, mapIO: pool)
        let materials = MaterialLibrary(textures: [], layers: [:])
        let history = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        let address = ColumnAddress(x: 0, z: 0)
        _ = try await store.inputs(address)
        let began = expectation(description: "Map worker occupied")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task {
            try await pool.run {
                began.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [began], timeout: 3)
        let pending = Task { try await store.cartographyColumns([address]) }
        try await waitForQueuedWork(pool, 2)
        XCTAssertEqual(pool.outstanding, 2)
        switch invalidation {
        case .refresh: await store.refresh(DocumentPersistence.world(world), affected: [address])
        case .cancel: pending.cancel()
        case .move: await store.setCartographyCenter(address.offset(TerrainRange.chunks + 3, 0))
        }
        gate.signal()
        try await busy.value
        do {
            _ = try await pending.value
            XCTFail("Stale cartography returned a column")
        } catch is CancellationError {}
        let cached = await store.cachedColumns([address])
        XCTAssertTrue(cached.isEmpty)
        let sources = await store.cartographyStatistics()
        XCTAssertEqual(sources.sources, invalidation == .cancel ? 1 : 0)
        await history.stop()
    }
}
