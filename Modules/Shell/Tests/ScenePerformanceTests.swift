import Concurrency
import Document
import Formats
import Maps
import MapsCore
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class ScenePerformanceTests: XCTestCase {
    func testFourMapModesSlicesAndLocalInvalidationWithoutWorldIO() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let scenario = try await MapWorkflowScenario()
        let fixture = scenario.fixture.data + Data("diamond_ore at 8,5,8; stone elsewhere".utf8)
        do {
            try await benchmark.measure(
                "map-modes", fixture: fixture, units: 4096, budget: 1000,
                operation: { try await scenario.modes() }, verify: { try await scenario.verifyModes($0) }, counters: { await scenario.counters() })
            try await benchmark.measure(
                "map-slice-edit", fixture: fixture, units: 4096, budget: 1000,
                operation: { try await scenario.sliceAndEdit() }, verify: { try await scenario.verifySliceAndEdit($0) }, counters: { await scenario.counters() }
            )
        } catch {
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }

    func testColdReadDecodeAndFirstLocalMapPublication() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let data = try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca"))
        var store: WorldStore?
        var maps: MapSession?
        var work: [String: Int] = [:]
        try await benchmark.measure(
            "map-cold-column", fixture: data, units: 4096, cache: "fresh-store-os-cache-uncontrolled", budget: 1000,
            prepare: {
                let reader = WorldStore(world: world)
                let session = MapSession()
                let document = WorldDocument(world: world) { try await reader.documentSource($0) }
                await session.connect(store: reader, materials: ScenarioFixture.materials, height: .overworld, document: document, bounds: nil)
                store = reader
                maps = session
            },
            operation: {
                let store = try XCTUnwrap(store)
                let maps = try XCTUnwrap(maps)
                _ = try await store.read(.init(x: 0, z: 0))
                maps.update(position: SIMD3(8, 8, 8), sideVisible: true)
                await maps.waitUntilIdle()
                return try XCTUnwrap(maps.frame)
            },
            verify: { frame in
                XCTAssertTrue(frame.isComplete)
                XCTAssertEqual(frame.depths?.filter { $0 >= 0 }.count, 256)
                let geometry = try XCTUnwrap(frame.geometry)
                let point = BlockPosition(x: 8, y: 15, z: 8)
                let coordinate = geometry.coordinate(point)
                XCTAssertEqual(
                    frame.exactPosition(
                        x: (Double(coordinate.x) + 0.5) / Double(geometry.width),
                        z: (Double(coordinate.y) + 0.5) / Double(geometry.height)), point)
                let statistics = await store?.statistics()
                XCTAssertEqual(statistics?.reads, 1)
                XCTAssertEqual(statistics?.decodes, 1)
                XCTAssertEqual(maps?.crossSections.compactMap(\.frame).count, 2)
                work = [
                    "reads": statistics?.reads ?? 0, "decodes": statistics?.decodes ?? 0,
                    "known_surface_pixels": frame.depths?.filter { $0 >= 0 }.count ?? 0,
                ]
            },
            cleanup: {
                await maps?.retire().value
                maps = nil
                store = nil
            }, counters: { work })
    }

    func testMapPublicationMovementAndReuseWithoutWorldIO() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        for z in -6...6 { for x in -6...6 { _ = try await store.read(ColumnAddress(x: x, z: z)) } }
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let maps = MapSession()
        await maps.connect(store: store, materials: ScenarioFixture.materials, height: .overworld, document: document, bounds: nil)
        let before = await store.statistics()
        let data = try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca"))
        try await benchmark.measure(
            "map-flight", fixture: data, units: 12, budget: 12_000,
            operation: {
                var planes: [(Int?, Bool)] = []
                for index in 0..<12 {
                    maps.update(position: SIMD3(8 + Double(index), 60, 8 + Double(index)), sideVisible: true)
                    await maps.waitUntilIdle()
                    for plane in maps.crossSections {
                        planes.append((plane.frame?.geometry?.plane, plane.frame?.geometry?.startsAtPlane == true))
                    }
                }
                return planes
            },
            verify: { planes in
                XCTAssertEqual(planes.count, 24)
                for (index, plane) in planes.enumerated() {
                    XCTAssertEqual(plane.0, 8 + index / 2)
                    XCTAssertTrue(plane.1)
                }
                let diagnostics = try JSONDecoder().decode(MapDiagnostics.self, from: await maps.diagnostics())
                XCTAssertEqual(diagnostics.history?.missingKnownColumns, 0)
                XCTAssertEqual(diagnostics.history?.source.pending, 0)
                let after = await store.statistics()
                XCTAssertEqual(after.reads, before.reads)
                XCTAssertEqual(after.decodes, before.decodes)
                XCTAssertNotNil(maps.frame)
                XCTAssertGreaterThan(diagnostics.surface?.knownPixels ?? 0, 0)
            })
        await maps.retire().value
    }

    func testWorldStoreColdAndWarmReads() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let world = try worldStoreFixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let addresses = (0..<16).map { ColumnAddress(x: $0, z: 0) }
        var store = WorldStore(world: world)
        for warm in [false, true] {
            try await benchmark.measure(
                warm ? "store-warm-16" : "store-cold-16", fixture: Data("16 stone Anvil3955 sections".utf8), units: 16,
                cache: warm ? "retained-store" : "fresh-store-os-cache-uncontrolled", budget: 1000,
                prepare: {
                    store = WorldStore(world: world)
                    if warm { for address in addresses { _ = try await store.read(address) } }
                },
                operation: {
                    try await withThrowingTaskGroup(of: ChunkColumn?.self) { group in
                        let reader = store
                        for address in addresses { group.addTask { try await reader.read(address) } }
                        var columns: [ChunkColumn] = []
                        for try await column in group { if let column { columns.append(column) } }
                        return columns
                    }
                },
                verify: { columns in
                    XCTAssertEqual(Set(columns.map(\.address)), Set(addresses))
                    for column in columns { XCTAssertEqual(column.sections[0]?.state(1, 1, 1).name, "minecraft:stone") }
                    let statistics = await store.statistics()
                    XCTAssertEqual(statistics.reads, 16)
                    XCTAssertEqual(statistics.decodes, 16)
                },
                counters: {
                    let statistics = await store.statistics()
                    return ["reads": statistics.reads, "decodes": statistics.decodes, "retained_bytes": statistics.bytes]
                })
        }
    }

    func testRefreshDuringPendingReads() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let world = try worldStoreFixture()
        defer { try? FileManager.default.removeItem(at: world) }
        var store: WorldStore?
        var pool: WorkPool?
        var cancellations = 0
        try await benchmark.measure(
            "store-refresh-pending", fixture: Data("four queued Anvil3955 sources; refresh x0".utf8), units: 4,
            cache: "fresh-store-one-read-slot", budget: 1000,
            prepare: {
                let worker = WorkPool(name: "Refresh measurement", count: 1)
                pool = worker
                store = WorldStore(world: world, io: worker)
                cancellations = 0
            },
            operation: {
                let store = try XCTUnwrap(store)
                let pool = try XCTUnwrap(pool)
                let gate = DispatchSemaphore(value: 0)
                defer { gate.signal() }
                let busy = Task { try await pool.run { gate.wait() } }
                try await waitForQueuedWork(pool, 1)
                let tasks = (0..<4).map { x in Task { try await store.source(.init(x: x, z: 0)) } }
                try await waitForQueuedWork(pool, 5)
                await store.refresh(DocumentPersistence.world(world), affected: [.init(x: 0, z: 0)])
                gate.signal()
                try await busy.value
                var ready = 0
                for (x, task) in tasks.enumerated() {
                    let source: ChunkSource?
                    do { source = try await task.value } catch is CancellationError {
                        cancellations += 1
                        source = try await store.source(.init(x: x, z: 0))
                    }
                    if source != nil { ready += 1 }
                }
                return ready
            }, verify: { ready in XCTAssertEqual(ready, 4) },
            counters: {
                let statistics = await store?.statistics()
                return ["reads": statistics?.reads ?? 0, "decodes": statistics?.decodes ?? 0, "cancelled_columns": cancellations]
            })
    }

    func testColdColumnsWithCartographyAndCompleteSurface() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let world = try worldStoreFixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let addresses = (0..<16).map { ColumnAddress(x: $0, z: 0) }
        var store: WorldStore?
        var history: MapOverview?
        var work: [String: Int] = [:]
        for drained in [false, true] {
            try await benchmark.measure(
                drained ? "store-map-drained-16" : "store-map-ready-16",
                fixture: Data("16 stone Anvil3955 sections; cartography enabled".utf8), units: 16,
                cache: "fresh-store-os-cache-uncontrolled", budget: 1000,
                prepare: {
                    let reader = WorldStore(world: world)
                    let overview = MapOverview(store: reader, materials: ScenarioFixture.materials)
                    await reader.configureCartography(materials: ScenarioFixture.materials, history: overview, view: DocumentView())
                    store = reader
                    history = overview
                },
                operation: {
                    let reader = try XCTUnwrap(store)
                    let columns = try await withThrowingTaskGroup(of: ChunkColumn?.self) { group in
                        for address in addresses { group.addTask { try await reader.read(address) } }
                        var columns: [ChunkColumn] = []
                        for try await column in group { if let column { columns.append(column) } }
                        return columns
                    }
                    if drained { await history?.waitUntilIdle() }
                    return columns
                },
                verify: { columns in
                    XCTAssertEqual(Set(columns.map(\.address)), Set(addresses))
                    for column in columns { XCTAssertEqual(column.sections[0]?.state(1, 1, 1).name, "minecraft:stone") }
                    await history?.waitUntilIdle()
                    let tiles = await history?.historyTiles
                    XCTAssertEqual(Set(tiles?.keys.map { $0 } ?? []), Set(addresses))
                    for tile in tiles?.values.map({ $0 }) ?? [] { XCTAssertTrue(tile.tile.heights?.allSatisfy { $0 == 15 } == true) }
                    let statistics = await store?.statistics()
                    XCTAssertEqual(statistics?.reads, 16)
                    XCTAssertEqual(statistics?.decodes, 16)
                    work = ["reads": statistics?.reads ?? 0, "decodes": statistics?.decodes ?? 0]
                },
                cleanup: {
                    await history?.stop()
                    history = nil
                    store = nil
                }, counters: { work })
        }
    }

    private func worldStoreFixture() throws -> URL {
        let world = try makeTestWorld()
        do {
            let source = try XCTUnwrap(AnvilReader(world: world).source(.init(x: 0, z: 0)))
            var reader = NBTReader(try AnvilReader.payload(source))
            guard case .compound(let original) = try reader.read() else { throw WorldError.invalid("Expected fixture compound") }
            let columns = try Dictionary(
                uniqueKeysWithValues: (1..<16).map { x in
                    var fields = original
                    fields["xPos"] = .int(Int32(x))
                    return (ColumnAddress(x: x, z: 0), try NBTWriter.encode(.compound(fields)))
                })
            try AnvilWriter.write(columns, to: world.appendingPathComponent("region"))
            return world
        } catch {
            try? FileManager.default.removeItem(at: world)
            throw error
        }
    }

    func testTerrainFlightTeleportAndReturnReachExactCoverage() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal device is unavailable") }
        let radius = benchmark.extended ? 512 : 16
        let store = WorldStore(world: world)
        let renderer = try MetalRenderer(device: device, materials: ScenarioFixture.materials, openedAt: 0, diagnostics: benchmark.mode)
        let (updates, publication) = AsyncStream<StreamingStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let coordinator = TerrainCoordinator(
            world: world, materials: ScenarioFixture.materials, renderer: renderer, radius: radius, store: store, publish: { publication.yield($0) })
        let data = try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca"))
        do {
            try await benchmark.measure(
                "terrain-flight-r\(radius)", fixture: data, units: radius, cache: "retained-store-signal-readiness-v1", budget: 20_000,
                operation: {
                    var statuses: [StreamingStatus] = []
                    for position in [SIMD3<Double>(8, 40, 8), SIMD3(24, 40, 8), SIMD3(2048, 40, 2048), SIMD3(8, 40, 8)] {
                        await coordinator.update(position: position)
                        statuses.append(try await Self.waitForTerrain(coordinator, updates: updates))
                    }
                    return statuses
                },
                verify: { statuses in
                    for status in statuses {
                        XCTAssertEqual(status.active, 0)
                        XCTAssertEqual(status.loaded + status.missing, status.requested)
                        XCTAssertTrue(status.errors.isEmpty)
                    }
                    XCTAssertEqual(statuses.first?.loaded, 1)
                    XCTAssertEqual(statuses.last?.loaded, 1)
                    XCTAssertGreaterThan(statuses.last?.cpuBytes ?? 0, 0)
                })
        } catch {
            publication.finish()
            await coordinator.finish()
            await renderer.finish()
            throw error
        }
        publication.finish()
        await coordinator.finish()
        await renderer.finish()
    }

    nonisolated static func waitForTerrain(_ coordinator: TerrainCoordinator, updates: AsyncStream<StreamingStatus>) async throws -> StreamingStatus {
        try await withThrowingTaskGroup(of: StreamingStatus.self) { group in
            group.addTask {
                var status = await coordinator.statistics()
                if status.active == 0 && status.loaded + status.missing == status.requested { return status }
                for await _ in updates {
                    try Task.checkCancellation()
                    status = await coordinator.statistics()
                    if !status.errors.isEmpty || status.active == 0 && status.loaded + status.missing == status.requested { return status }
                }
                throw CancellationError()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                throw WorldError.invalid("Terrain readiness publication timed out")
            }
            defer { group.cancelAll() }
            guard let status = try await group.next() else { throw CancellationError() }
            return status
        }
    }

    func testOffscreenGPUCompletionKeepsIdenticalPixelsInEveryMode() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal device is unavailable") }
        let column = try XCTUnwrap(AnvilReader(world: world).read(ColumnAddress(x: 0, z: 0)))
        let packet = TerrainMesher.build(column, neighbors: [:], materials: ScenarioFixture.materials)
        XCTAssertFalse(packet.opaque.isEmpty)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 256, height: 160, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let position = SIMD3<Double>(28, 24, -20)
        let forward = simd_normalize(SIMD3<Float>(8, 8, 8) - SIMD3<Float>(position))
        let camera = CameraSnapshot(position: position, forward: forward, aspect: 1.6, inputAt: nil)
        let frame = DrawableFrame(texture: texture, camera: camera, selection: nil)
        let renderer = try MetalRenderer(device: device, materials: ScenarioFixture.materials, openedAt: 0, diagnostics: benchmark.mode)
        _ = await renderer.retain([column.address], revision: 1)
        _ = try await renderer.install(packet)
        let reference = try MetalRenderer(device: device, materials: ScenarioFixture.materials, openedAt: 0, diagnostics: .off)
        _ = await reference.retain([column.address], revision: 1)
        _ = try await reference.install(packet)
        try await draw(reference, frame: frame)
        let expected = pixels(texture)
        XCTAssertGreaterThan(Set(stride(from: 0, to: expected.count, by: 4).map { Array(expected[$0..<($0 + 4)]) }).count, 1)
        let data = try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca"))
        try await benchmark.measure(
            "render-32", fixture: data, units: 32, budget: 1000,
            operation: {
                for _ in 0..<32 { try await self.draw(renderer, frame: frame) }
            },
            verify: { _ in
                XCTAssertEqual(self.pixels(texture), expected)
                let encoded = await renderer.report()
                let report = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
                XCTAssertEqual(report["gpu_in_flight"] as? Int, 0)
                XCTAssertEqual(report["presented_frames"] as? Int, 0)
                XCTAssertTrue(report["session_presented_fps"] is NSNull)
            })
        await renderer.finish()
        await reference.finish()
    }

    private func draw(_ renderer: MetalRenderer, frame: DrawableFrame) async throws {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
    }

    private func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }
}
