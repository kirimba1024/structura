import Document
import Formats
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class EntityAnchorWorkflowTests: XCTestCase {
    func testSingleMoveAndStructureCopyKeepTheRightReferencesThroughSaveAndUndo() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world, persistence: DocumentPersistence.world(world), sourcesChanged: { await store.refresh($0, affected: $1) }) {
            try await store.documentSource($0)
        }
        let bee = node("bee", at: [0.5, 1.5, 0.5], fields: ["hive_pos": .ints([0, 0, 0]), "flower_pos": .ints([1, 0, 0])])
        let horse = node("horse", at: [0.5, 2.5, 0.5], fields: ["leash": .ints([1, 0, 1])])
        let object = BlockEntity(position: .zero, data: .compound(["id": .string("minecraft:end_gateway"), "exit_portal": .ints([2, 10, 3])]))
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(4, 4, 4), palette: [.air, BlockState(name: "minecraft:end_gateway", properties: [:])],
            indices: [1] + Array(repeating: 0, count: 63), objects: [object], entities: [bee, horse])
        let origin = BlockPosition(x: 2, y: 2, z: 2)
        let region = value.selection(at: origin)
        _ = try await document.edit([RegionEdit(selection: region, pasting: value)], label: "Paste", id: UUID())
        let initialValue = try await document.column(.init(x: 0, z: 0))
        let initial = try XCTUnwrap(initialValue)
        let selected = try XCTUnwrap(initial.entities.first { $0.id == "minecraft:horse" })
        let point = try EntityTree.block(selected.data)
        let request = SelectionRequest(selection: BlockSelection(point, point), entity: selected)
        let captured = try await document.readSelection(request)
        let plan = try PlacementPlan(clipboard: captured.value, origin: point, source: captured, blocks: false).movingEntity(to: SIMD3(12.5, 3.25, 3.5))
        _ = try await document.edit(plan.edits(), label: "Move horse", id: UUID())
        let movedValue = try await document.column(.init(x: 0, z: 0))
        let moved = try XCTUnwrap(movedValue)
        let movedHorse = try XCTUnwrap(moved.entities.first { $0.id == selected.id })
        XCTAssertEqual(movedHorse.position, SIMD3(12.5, 3.25, 3.5))
        XCTAssertEqual(movedHorse.data["leash"], selected.data["leash"])
        let structure = try await document.readSelection(SelectionRequest(selection: region))
        let copy = PlacementPlan(clipboard: structure.value, origin: .init(x: 8, y: 2, z: 2))
        _ = try await document.edit(copy.edits(), label: "Copy structure", id: UUID())
        _ = try await document.save()
        let disk = try XCTUnwrap(AnvilReader(world: world).documentSource(.init(x: 0, z: 0)))
        let bees = disk.column.entities.filter { $0.id == "minecraft:bee" }.sorted { $0.position.x < $1.position.x }
        XCTAssertEqual(bees.count, 2)
        XCTAssertEqual(bees.map { $0.data["hive_pos"] }, [.ints([2, 2, 2]), .ints([8, 2, 2])])
        XCTAssertEqual(bees.map { $0.data["flower_pos"] }, [.ints([3, 2, 2]), .ints([9, 2, 2])])
        XCTAssertEqual(disk.column.blockEntities.first { $0.position.x == 8 }?.data["exit_portal"], .ints([10, 12, 5]))
        XCTAssertEqual(disk.column.entities.first { $0.id == selected.id }?.data["leash"], selected.data["leash"])
        _ = try await document.undo(id: UUID())
        let undoneValue = try await document.column(.init(x: 0, z: 0))
        let undone = try XCTUnwrap(undoneValue)
        XCTAssertEqual(undone.entities.filter { $0.id == "minecraft:bee" }.count, 1)
        XCTAssertEqual(undone.entities.first { $0.id == selected.id }?.data, movedHorse.data)
        let group = try await document.readSelection(SelectionRequest(selection: region))
        var nodes = group.value.entities ?? []
        if case .compound(var fields) = nodes[0] {
            fields["Health"] = .float(7)
            nodes[0] = .compound(fields)
        }
        let text = try SNBT.encode(.compound(["Entities": .list(type: 10, nodes)]))
        let edit = try EntityNBTEdit(original: group.value, request: .init(selection: region), text: text, baseline: nil, remove: false)
        _ = try await document.edit(edit.proposal.validatedEdits(), label: "Edit group", id: UUID())
        let editedValue = try await document.column(.init(x: 0, z: 0))
        let edited = try XCTUnwrap(editedValue)
        XCTAssertEqual(edited.entities.first { $0.id == "minecraft:bee" }?.data["hive_pos"], .ints([2, 2, 2]))
    }

    private func node(_ id: String, at point: [Double], fields: [String: NBT]) -> NBT {
        .compound(
            fields.merging(["id": .string("minecraft:" + id), "Pos": .list(type: 6, point.map(NBT.double)), "Foreign": .list(type: 4, [])]) { a, _ in a })
    }
}
