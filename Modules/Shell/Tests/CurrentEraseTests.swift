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
        let roots = ["cow", "item", "boat", "item_frame"].enumerated().map { index, id in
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
        let original = try await document.column(point.column)?.entities.map(\.data)
        for (creatures, items, remaining) in [
            (false, true, Set(["cow", "boat", "item_frame"])), (true, false, Set(["item"])), (true, true, Set<String>()),
        ] {
            let edit = RegionEdit(
                selection: BlockSelection(point, point), removingEntities: false, cells: [point], removeCreatures: creatures, removeItems: items)
            _ = try await document.edit([edit], label: "Erase stroke", id: UUID())
            let column = try await document.column(point.column)
            XCTAssertEqual(Set(column?.entities.map { $0.id.minecraftPath } ?? []), remaining)
            _ = try await document.undo(id: UUID())
            let restored = try await document.column(point.column)
            XCTAssertEqual(restored?.entities.map(\.data), original)
        }
    }

    @MainActor func testEraseRaySkipsTheDisabledCategoryAndPlayerBeforeChoosingATarget() async throws {
        let target = BlockPosition(x: 12, y: 2, z: 2)
        let surface = BlockPosition(x: target.x, y: 0, z: target.z)
        func root(_ type: String, _ y: Double, _ uuid: Int32) -> NBT {
            var fields = NBTCompound([
                "id": .string("minecraft:" + type), "UUID": .ints([0, 0, 0, uuid]),
                "Pos": .list(type: 6, [.double(12.5), .double(y), .double(2.5)]),
            ])
            if type == "item" { fields["Item"] = .compound(["id": .string("minecraft:apple"), "count": .int(1)]) }
            return .compound(fields)
        }
        for (targetType, ignoredType) in [("cow", "item"), ("item", "cow")] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            var source = fixture.value
            let ignored = root(ignoredType, 5, 2)
            source.entities = [root(targetType, 2, 1), ignored]
            try StructureFormat.write(source, to: fixture.file)
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            session.choosePointerTool(.erase)
            session.viewOptions.showsCreatures = true
            editing.setApplyImmediately(false)
            editing.brushModel.eraseBlocks = false
            editing.brushModel.eraseCreatures = targetType == "cow"
            editing.brushModel.eraseItems = targetType == "item"
            var ray = BlockRay(origin: SIMD3(12.5, 10, 2.5), direction: SIMD3(0, -1, 0))
            ray.additionalEntities = try WorldEntity.read(.list(type: 10, [root("player", 7, 3)]))
            let before = try await editing.document.column(surface.column)
            let retained = try XCTUnwrap(before?.entities.first { $0.id == "minecraft:" + ignoredType }?.data)

            for point in [target, surface] {
                session.hover(ray)
                await session.inspection.waitUntilIdle()
                XCTAssertEqual(editing.brushCursorTarget, point)
                if point == target {
                    XCTAssertEqual(session.inspection.entity?.id, "minecraft:" + targetType)
                } else {
                    XCTAssertNil(session.inspection.entity)
                    XCTAssertEqual(session.inspection.block, surface)
                }

                editing.beginStroke(session.sceneRay(ray))
                editing.releaseStroke()
                await editing.waitForStroke()
                await editing.previewWork.wait()
                XCTAssertEqual(try editing.preview?.validatedEdits().first?.cells, [point])
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                editing.apply()
                await editing.waitForAction()
                editing.brushModel.eraseBlocks = true
            }
            let column = try await editing.document.column(surface.column)
            XCTAssertEqual(column?.entities.map(\.data), [retained])
            XCTAssertEqual(column?.sections[surface.section]?.state(surface.x & 15, surface.y & 15, surface.z & 15), .air)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 2)
            session.choosePointerTool(.select)
            session.hover(ray)
            await session.inspection.waitUntilIdle()
            XCTAssertEqual(session.inspection.entity?.id, "minecraft:player")
            await session.shutdown()
        }
    }
}
