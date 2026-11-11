import Document
import Formats
import MapsCore
import Meshing
import Minecraft
import Streaming
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class CurrentEraseTests: XCTestCase {
    func testEraseSeparatesDroppedItemsCreaturesAndPlayersAndUndoRestoresEverything() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let roots = ["cow", "item"].enumerated().map { index, id in
            NBT.compound([
                "id": .string("minecraft:" + id), "UUID": .ints([1, 2, 3, Int32(index)]),
                "Pos": .list(type: 6, [.double(2.5), .double(1), .double(2.5)]),
            ])
        }
        let player = NBT.compound([
            "id": .string("minecraft:player"), "UUID": .ints([0, 0, 0, 99]), "Pos": .list(type: 6, [.double(2.5), .double(1), .double(2.5)]),
        ])
        XCTAssertThrowsError(try WorldEntity.validateRoots([player]))
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(5, 5, 5), palette: [.air], indices: [UInt32](repeating: 0, count: 125), objects: [], entities: roots)
        let file = directory.appendingPathComponent("source.nbt")
        try StructureFormat.write(value, to: file)
        let source = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: DocumentPersistence.structure(source)) {
            try await store.documentSource($0)
        }
        let point = BlockPosition(x: 2, y: 1, z: 2)
        for (creatures, items, remaining) in [(false, true, Set(["cow"])), (true, false, Set(["item"])), (true, true, Set<String>())] {
            let edit = RegionEdit(
                selection: BlockSelection(point, point), removingEntities: false, cells: [point], removeCreatures: creatures, removeItems: items)
            _ = try await document.edit([edit], label: "Erase stroke", id: UUID())
            let column = try await document.column(point.column)
            XCTAssertEqual(Set(column?.entities.map { $0.id.minecraftPath } ?? []), remaining)
            _ = try await document.undo(id: UUID())
            let restored = try await document.column(point.column)
            XCTAssertEqual(restored?.entities.map(\.data), try WorldEntity.read(.list(type: 10, roots)).map(\.data))
        }
    }
}
