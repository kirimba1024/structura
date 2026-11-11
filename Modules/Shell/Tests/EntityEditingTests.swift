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

final class EntityEditingTests: XCTestCase {
    private var entity: NBT {
        .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]), "Pos": .list(type: 6, [.double(0.5), .double(0.25), .double(0.5)]),
            "Health": .float(13),
            "Passengers": .list(
                type: 10,
                [
                    .compound([
                        "id": .string("minecraft:chicken"), "UUID": .ints([5, 6, 7, 8]),
                        "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]), "Owner": .ints([1, 2, 3, 4]),
                    ])
                ]),
        ])
    }
    private var clipboard: BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: SIMD3(1, 2, 1), palette: [BlockState.air], indices: [0, 0], objects: [], entities: [entity])
    }

    func testEntityFormatsKeepTypedNBTAndPassengers() throws {
        for version: Int? in [nil, 2, 3] {
            let root = try StructureFormat.root(clipboard, spongeVersion: version)
            let restored = try StructureFormat.read(root)
            XCTAssertEqual(restored.entities, [entity])
        }
        let flattened = try WorldEntity.read(.list(type: 10, [entity, entity]))
        XCTAssertEqual(flattened.count, 4)
        XCTAssertEqual(try EntityTree.roots(flattened), [entity, entity])
    }

    func testCopyChangesUUIDsAndInternalReferences() throws {
        let copy = try XCTUnwrap(EntityTree.translated([entity], by: SIMD3(2, 3, 4), copy: true).first)
        XCTAssertNotEqual(copy["UUID"], entity["UUID"])
        XCTAssertEqual(copy["Passengers"]?.items.first?["Owner"], copy["UUID"])
        XCTAssertEqual(try EntityTree.position(copy), SIMD3(2.5, 3.25, 4.5))
        XCTAssertEqual(try EntityTree.position(copy["Passengers"]!.items[0]), SIMD3(2.5, 4, 4.5))
        XCTAssertEqual(copy["Health"], .float(13))
        let player = NBT.compound(["id": .string("minecraft:player"), "Pos": entity["Pos"]!])
        XCTAssertThrowsError(try EntityTree.translated([player], by: .zero))
    }

    func testPasteMoveUndoSaveAndReopenEntities() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }

        func open() async throws -> WorldDocument {
            let store = WorldStore(world: world)
            let doc = WorldDocument(world: world, persistence: DocumentPersistence.world(world), sourcesChanged: { await store.refresh($0, affected: $1) }) {
                try await store.documentSource($0)
            }
            return doc
        }
        let doc = try await open()
        let address = ColumnAddress(x: 0, z: 0)
        let start = BlockPosition(x: 2, y: 2, z: 2)
        let region = clipboard.selection(at: start)
        _ = try await doc.edit([RegionEdit(selection: region, pasting: clipboard)], label: "Paste", id: UUID())
        let copied = try await doc.readSelection(SelectionRequest(selection: region))
        let id = copied.value.entities!.first!["UUID"]
        let destination = copied.value.selection(at: BlockPosition(x: 2, y: 3, z: 2))
        _ = try await doc.edit(
            [
                RegionEdit(selection: region, state: BlockState.air, removeEntities: true),
                RegionEdit(selection: destination, pasting: copied.value, preserveEntityIDs: true),
            ], label: "Move", id: UUID())
        do {
            let moved = try await doc.column(address)
            XCTAssertEqual(moved?.entities.count, 2)
            XCTAssertEqual(moved?.entities.first?.position, SIMD3(2.5, 3.25, 2.5))
            XCTAssertEqual(moved?.entities.first?.data["UUID"], id)
        }
        _ = try await doc.save()
        let reopened = try await open()
        let fresh = await reopened.status()
        XCTAssertFalse(fresh.canUndo)
        XCTAssertFalse(fresh.canRedo)
        _ = try await doc.undo(id: UUID())
        _ = try await doc.save()
        do {
            let disk = try XCTUnwrap(AnvilReader(world: world).documentSource(address))
            XCTAssertEqual(disk.column.entities.count, 2)
            XCTAssertEqual(disk.column.entities.first?.position, SIMD3(2.5, 2.25, 2.5))
        }
        _ = try await doc.undo(id: UUID())
        _ = try await doc.save()
        XCTAssertEqual(try AnvilReader(world: world).documentSource(address)?.column.entities, [])
    }
}
