import Document
import Formats
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class EntityMoveScenario {
    let fixture: ScenarioFixture
    private let entities: [NBT]
    private var document: WorldDocument?
    private var captured: CapturedSelection?
    private var edits: [RegionEdit] = []

    init() throws {
        entities = (0..<64).map { index in
            let id: [Int32] = [0, 0, 1, Int32(index + 1)]
            let item = NBT.compound(["id": .string("minecraft:diamond"), "count": .int(7), "Unknown": .short(42)])
            let position: [NBT] = [.double(Double(index % 8) + 0.5), .double(0.25), .double(Double(index / 8) + 0.5)]
            let passenger = NBT.compound([
                "id": .string("minecraft:chicken"), "UUID": .ints([0, 0, 2, Int32(index + 1)]),
                "Owner": .ints(id), "Pos": .list(type: 6, position), "Unknown": .long(99),
            ])
            return .compound([
                "id": .string("minecraft:pig"), "UUID": .ints(id), "Pos": .list(type: 6, position), "Health": .float(13),
                "Inventory": .list(type: 10, [item]), "Passengers": .list(type: 10, [passenger]),
            ])
        }
        fixture = try ScenarioFixture(size: SIMD3(32, 16, 16), entities: entities)
    }

    func prepare() async throws {
        let document = try await fixture.document()
        self.document = document
        let source = BlockSelection(BlockPosition(x: 0, y: 0, z: 0), BlockPosition(x: 15, y: 15, z: 15))
        let destination = BlockSelection(BlockPosition(x: 16, y: 0, z: 0), BlockPosition(x: 31, y: 15, z: 15))
        let copied = try await document.readSelection(SelectionRequest(selection: source))
        captured = copied
        edits = [
            RegionEdit(selection: source, removingEntities: true),
            RegionEdit(selection: destination, pasting: copied.value, preserveEntityIDs: true, blocks: false),
        ]
    }

    func execute() async throws -> UInt64 {
        let document = try XCTUnwrap(document)
        _ = try await document.edit(edits, label: "Move creatures", id: UUID())
        _ = try await document.undo(id: UUID())
        let change = try await document.redo(id: UUID())
        return change.revision
    }

    func verify(revision: UInt64) async throws {
        let document = try XCTUnwrap(document)
        let original = try await document.column(ColumnAddress(x: 0, z: 0))
        XCTAssertTrue(original?.entities.isEmpty == true)
        let column = try await document.column(ColumnAddress(x: 1, z: 0))
        let moved = try XCTUnwrap(column)
        let roots = try EntityTree.roots(moved.entities)
        XCTAssertEqual(roots.count, 64)
        for root in roots { try verify(root) }
        let status = await document.status()
        XCTAssertEqual(status.revision, revision)
    }

    private func verify(_ root: NBT) throws {
        let expected = try XCTUnwrap(entities.first { $0["UUID"] == root["UUID"] })
        XCTAssertEqual(root["Inventory"], expected["Inventory"])
        XCTAssertEqual(root["Health"], .float(13))
        XCTAssertEqual(root["Passengers"]?.items.first?["Owner"], root["UUID"])
        XCTAssertEqual(root["Passengers"]?.items.first?["Unknown"], .long(99))
        XCTAssertEqual(try EntityTree.position(root), try EntityTree.position(expected) + SIMD3(16, 0, 0))
    }

    func undo() async throws {
        let document = try XCTUnwrap(document)
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(try EntityTree.roots(restored?.entities ?? []).count, 64)
    }
}
