import Assets
import Document
import Formats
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

func waitForTerrain(_ coordinator: TerrainCoordinator) async throws -> StreamingStatus {
    for _ in 0..<1000 {
        let status = await coordinator.statistics()
        if status.active == 0 { return status }
        try await Task.sleep(for: .milliseconds(5))
    }
    XCTFail("Streaming did not settle")
    return await coordinator.statistics()
}

@MainActor final class StreamingMoveScenario {
    let world: URL
    let document: WorldDocument
    let coordinator: TerrainCoordinator
    private let scene = RecordingTerrainDestination()
    private let columns: [ColumnAddress: ChunkColumn]
    private let materials = MaterialLibrary(textures: [], layers: ["stone": 1])
    private let selection = BlockSelection(.init(x: -2605, y: 101, z: 1961), .init(x: -2587, y: 104, z: 1973))
    private var source: CapturedSelection?
    private var plan: PlacementPlan?

    init() throws {
        world = try makeTestWorld()
        let origin = BlockPosition(x: -2608, y: 96, z: 1952)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(32, 16, 32), palette: [.air, BlockState(name: "minecraft:stone", properties: [:])],
            indices: (0..<16384).map { $0 / (32 * 32) < 8 ? 1 : 0 }, objects: [])
        columns = try ClipboardColumns.build(value, at: origin)
        let changes = try columns.mapValues { column in
            try NBTWriter.encode(
                .compound([
                    "DataVersion": .int(3955), "Status": .string("minecraft:full"), "xPos": .int(Int32(column.address.x)),
                    "zPos": .int(Int32(column.address.z)),
                    "sections": .list(
                        type: 10,
                        column.sections.values.sorted { $0.y < $1.y }.map { .compound(["Y": .byte(Int8($0.y)), "block_states": AnvilWriter.blockStates($0)]) }),
                ]))
        }
        try AnvilWriter.write(changes, to: world.appendingPathComponent("region"))
        let store = WorldStore(world: world)
        document = WorldDocument(world: world) { try await store.documentSource($0) }
        coordinator = TerrainCoordinator(world: world, materials: materials, renderer: scene, radius: 48, store: store) { _ in }
    }

    func prepare() async throws {
        await coordinator.update(position: SIMD3(-2596, 112, 1968))
        _ = try await waitForTerrain(coordinator)
        XCTAssertEqual(selection.dimensions, SIMD3(19, 4, 13))
        source = try await document.readSelection(SelectionRequest(selection: selection))
        plan = PlacementPlan(clipboard: try XCTUnwrap(source).value, origin: selection.lower + SIMD3(4, 2, 5), source: .init(selection: selection))
    }

    func move() async throws {
        let plan = try XCTUnwrap(plan)
        let moved = try await document.edit(plan.edits(), label: "Move", id: UUID())
        await coordinator.invalidate(moved)
        _ = try await waitForTerrain(coordinator)
        let destination = try await document.readSelection(SelectionRequest(selection: plan.clipboard.selection(at: plan.origin)))
        XCTAssertEqual(destination.value.indices, source?.value.indices)
        XCTAssertEqual(destination.value.palette, source?.value.palette)
    }

    func undoAndRedo() async throws {
        for action in 0..<2 { try await transition(undo: action == 0) }
    }

    private func transition(undo: Bool) async throws {
        let change = undo ? try await document.undo(id: UUID()) : try await document.redo(id: UUID())
        await coordinator.invalidate(change)
        let state = try await waitForTerrain(coordinator)
        XCTAssertTrue(state.errors.isEmpty)
        try await verifyMeshes(revision: change.revision)
    }

    private func verifyMeshes(revision: UInt64) async throws {
        var current: [ColumnAddress: ChunkColumn] = [:]
        for address in columns.keys { current[address] = try await document.column(address) }
        for (address, column) in current {
            let installed = await scene.packet(address)
            let expected = TerrainMesher.build(column, neighbors: current, materials: materials)
            XCTAssertEqual(installed?.revision, revision)
            XCTAssertEqual(installed?.opaque, expected.opaque.map(\.position), "\(address)")
        }
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}
