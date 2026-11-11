import Assets
import Document
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class WarmMapFlightScenario {
    let world: URL
    let store: WorldStore
    let document: WorldDocument
    let overview: MapOverview
    private var products: TerrainProducts!
    let map: WorldMap
    let address = ColumnAddress(x: 0, z: 0)
    let point = BlockPosition(x: 1, y: 15, z: 1)
    private let frames = WarmMapFlightFrames()
    private let geometry = MapGeometry(
        bounds: BlockSelection(.init(x: 0, y: -64, z: 0), .init(x: 15, y: 319, z: 15)), projection: .top, mode: .surface, plane: 0)
    private let materials = MaterialLibrary(
        textures: [TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(90), 120, 150, 255], count: 256).flatMap { $0 })], layers: ["stone": 0])

    init() throws {
        world = try makeTestWorld()
        store = WorldStore(world: world)
        let store = store
        document = WorldDocument(world: world) { try await store.documentSource($0) }
        overview = MapOverview(store: store, materials: materials)
        products = TerrainProducts(
            world: world, materials: materials, cache: TerrainCache(directory: world.appendingPathComponent("terrain-cache")), store: store)
        let frames = frames
        map = WorldMap(store: store, materials: materials, localPresentation: true) { frames.values.append($0) }
    }

    func prepare() async throws {
        let cold = try await products.prepare(address)
        XCTAssertFalse(try XCTUnwrap(cold).reused)
        await products.finish()
        products = TerrainProducts(
            world: world, materials: materials,
            cache: TerrainCache(directory: world.appendingPathComponent("terrain-cache"), memoryLimit: 0), store: store)
        await store.configureCartography(materials: materials, history: overview, view: await document.snapshot())
        await map.useOverview(overview)
    }

    func flyWhileEditing() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<48 { group.addTask { try await self.warmFlight() } }
            group.addTask { try await self.editAndUndo() }
            try await group.waitForAll()
        }
        await overview.waitUntilIdle()
        let restored = await document.snapshot()
        for (index, projection) in OrthographicProjection.allCases.enumerated() {
            let projected = MapGeometry(
                bounds: geometry.bounds, projection: projection, mode: .projection,
                plane: projection.reverseDepth
                    ? Int(geometry.bounds.upper.vector[projection.depthAxis]) : Int(geometry.bounds.lower.vector[projection.depthAxis]))
            await map.update(geometry: projected, view: restored, revision: UInt64(100 + index))
            await map.waitUntilIdle()
            let frame = try XCTUnwrap(frames.values.last)
            XCTAssertEqual(frame.revision, UInt64(100 + index))
            XCTAssertEqual(frame.documentRevision, restored.revision)
            XCTAssertTrue(frame.isComplete)
            XCTAssertTrue(frame.known?.allSatisfy { $0 != 0 } == true)
        }
        await map.update(geometry: geometry, view: restored, revision: 1000)
        await map.update(geometry: geometry, view: restored, revision: 999)
        await map.waitUntilIdle()
    }

    private func warmFlight() async throws {
        let result = try await products.prepare(address)
        XCTAssertTrue(try XCTUnwrap(result).reused)
    }

    private func editAndUndo() async throws {
        for index in 0..<12 {
            let change = try await document.fill(BlockSelection(point, point), with: .air, id: UUID())
            await store.updateCartography(view: change.view, affected: [address])
            await map.update(geometry: geometry, view: change.view, revision: UInt64(index * 2 + 1))
            let restored = try await document.undo(id: UUID())
            await store.updateCartography(view: restored.view, affected: [address])
            await map.update(geometry: geometry, view: restored.view, revision: UInt64(index * 2 + 2))
        }
    }

    func verifyRestoredWorldAndMap() async throws {
        let column = try await document.column(address)
        XCTAssertEqual(column?.sections[0]?.state(1, 15, 1).name, "minecraft:stone")
        let latest = try XCTUnwrap(frames.values.last)
        XCTAssertEqual(latest.revision, 1000)
        XCTAssertTrue(latest.isComplete)
        XCTAssertEqual(latest.depths?[17], 304)
        XCTAssertTrue(latest.known?.allSatisfy { $0 != 0 } == true)
        let snapshot = await document.snapshot()
        XCTAssertEqual(latest.documentRevision, snapshot.revision)
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        let statistics = await products.statistics()
        XCTAssertEqual(statistics.meshBuilds, 0)
        XCTAssertEqual(statistics.cache?.diskHits, 48)
        XCTAssertEqual(statistics.cache?.memoryBytes, 0)
        XCTAssertNil(statistics.cache?.warning)
    }

    func finish() async {
        await map.finish()
        await overview.stop()
        await products.finish()
        products = nil
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}

@MainActor private final class WarmMapFlightFrames {
    var values: [MapFrame] = []
}
