import Assets
import Concurrency
import Document
import Formats
import Jigsaw
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Concurrency
@testable import Editing
@testable import Shell
@testable import WorldModel

@MainActor final class EditorFeedbackTests: XCTestCase {
    func testMapClickChoosesTheExactEntitySharingABlockAndSwitchesToSelect() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        fixture.session.choosePointerTool(.paint)
        let expected = fixture.value.entities![1]
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [expected])).first)
        fixture.session.selectMapEntity(MapEntity(name: "Cow", position: BlockPosition(x: 2, y: 1, z: 2), entity: entity))
        await editing.waitForSelection()
        XCTAssertEqual(editing.brushModel.pointerTool, .select)
        XCTAssertEqual(editing.selectedEntity?.data, expected)
        let region = MapViewRegion(center: SIMD3(2, 0, 2), span: 16, projection: .top)
        let marker = MapEntity(name: "Cow", position: BlockPosition(x: 2, y: 1, z: 2), icon: "cow", entity: entity)
        let size = CGSize(width: 320, height: 320)
        let image = try XCTUnwrap(PixelImage.rgba(Data(repeating: 255, count: 32), width: 2, height: 4))
        let images = ["cow": image]
        for icons in [false, true] {
            let fallback = MapMarkerLayout.visible([marker], region: region, size: size, icons: icons)
            XCTAssertEqual(MapMarkerLayout.hit(CGPoint(x: 166, y: 160), markers: fallback)?.entity, entity)
            XCTAssertNil(MapMarkerLayout.hit(CGPoint(x: 160, y: 170), markers: fallback))
        }
        let markers = MapMarkerLayout.visible([marker], region: region, size: size, icons: true, images: images)
        XCTAssertEqual(MapMarkerLayout.hit(CGPoint(x: 160, y: 171), markers: markers)?.entity, entity)
        XCTAssertNil(MapMarkerLayout.hit(CGPoint(x: 171, y: 160), markers: markers))
        await fixture.session.shutdown()
    }

    func testPaintCannotSelectAnEntityAndEscapeCancelsItsGhost() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.setApplyImmediately(false)
        editing.brushModel.pointerTool = .paint
        editing.brushModel.brushRadius = 0
        let ray = fixture.ray(2.5)
        editing.pick(ray, extending: false)
        await editing.waitForSelection()
        XCTAssertNil(editing.selectedEntity)
        editing.beginStroke(ray)
        editing.releaseStroke()
        await editing.waitForAction()
        await editing.waitForStroke()
        XCTAssertNotNil(editing.preview)
        let before = await editing.document.status().revision
        XCTAssertTrue(fixture.session.cancelGhost())
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertNil(fixture.session.sheet)
        let after = await editing.document.status().revision
        XCTAssertEqual(before, after)
        await fixture.session.shutdown()
    }

    func testEntityDragPreservesNBTAndIdentityAcrossColumnsWithPreviewImmediateAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let drag = fixture.session.entityDrag
        drag.begin(fixture.ray(2.1), editing: editing)
        for x in [8.5, 12.5, 20.5] { drag.move(fixture.ray(x)) }
        drag.release()
        drag.move(fixture.ray(25.5))
        await drag.waitUntilIdle()
        let proposal = try XCTUnwrap(editing.preview)
        XCTAssertNotNil(proposal.placement?.source?.entity)
        XCTAssertFalse(proposal.placement!.blocks)
        let original = try await editing.document.column(ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(original?.entities.count, 2)
        editing.apply()
        await editing.waitForAction()
        let moved = try await editing.document.column(ColumnAddress(x: 1, z: 0))
        XCTAssertEqual(moved?.entities.count, 1)
        XCTAssertEqual(moved?.entities.first?.data["CustomCow"], .long(42))
        XCTAssertEqual(try XCTUnwrap(moved?.entities.first?.position.x), 20.1, accuracy: 0.00001)
        let entry = try XCTUnwrap(editing.statusModel.history.entries.last)
        XCTAssertFalse(entry.countsBlocks)
        XCTAssertEqual(entry.summary, entry.label)
        XCTAssertFalse(editing.statusModel.message.contains("blocks"))
        XCTAssertFalse(EditorCommand.undo.hint(in: editing).contains("blocks"))
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.message.contains("blocks"))
        let restored = try await editing.document.column(ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(restored?.entities.count, 2)
        editing.brushModel.applyImmediately = true
        drag.begin(fixture.ray(2.1), editing: editing)
        drag.move(fixture.ray(20.5))
        drag.release()
        await drag.waitUntilIdle()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        let immediate = try await editing.document.column(ColumnAddress(x: 1, z: 0))
        XCTAssertEqual(immediate?.entities.count, 1)
        await fixture.session.shutdown()
    }

    func testStructureWorkshopRetainsParentAndExportsAllEditedContents() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition.zero
        parent.replacePreview(
            try .edit(
                RegionEdit(selection: BlockSelection(point, point), state: BlockState(name: "minecraft:gold_block", properties: [:])), label: "Parent change"),
            accepting: parent.previewDataInput)
        parent.apply()
        await parent.waitForAction()
        let revision = await parent.document.status().revision
        let file = fixture.root.appendingPathComponent("child.nbt")
        try StructureFormat.write(fixture.value, to: file)
        try await fixture.session.workshop.openForEditing(file)
        let child = try XCTUnwrap(fixture.session.workshop.editor)
        XCTAssertTrue(child.issues === fixture.session.issues)
        XCTAssertTrue(child.preferences === fixture.session.preferences)
        await child.waitForOpening()
        let source = try XCTUnwrap(child.editing, child.details)
        XCTAssertFalse(source.document === parent.document)
        source.replacePreview(
            try .edit(
                RegionEdit(selection: BlockSelection(point, point), state: BlockState(name: "minecraft:diamond_block", properties: [:])), label: "Child change"),
            accepting: source.previewDataInput)
        source.apply()
        await source.waitForAction()
        try await source.saveAccepted()
        let reopened = try StructureFormat.read(file)
        XCTAssertEqual(reopened.state(point)?.name, "minecraft:diamond_block")
        XCTAssertEqual(reopened.entities, fixture.value.entities)
        XCTAssertEqual(reopened.objects.first?.data["CustomChest"], .long(99))
        try await fixture.session.workshop.placeInDocument()
        XCTAssertFalse(fixture.session.workshop.active)
        XCTAssertTrue(fixture.session.editing === parent)
        XCTAssertEqual(parent.placement.stamp?.clipboard.entities, reopened.entities)
        XCTAssertNil(parent.preview)
        let after = await parent.document.status().revision
        XCTAssertEqual(after, revision)
        XCTAssertTrue(parent.statusModel.isDirty)
        await fixture.session.shutdown()
    }

    func testFocusLossCancelsQueuedEntityDragWithoutChangingDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let drag = fixture.session.entityDrag
        editing.brushModel.applyImmediately = true
        drag.begin(fixture.ray(2.1), editing: editing)
        drag.move(fixture.ray(20.5))
        drag.release()
        fixture.session.releaseInput()
        await drag.waitUntilIdle()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        let original = try await editing.document.column(ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(original?.entities.count, 2)
        let status = await editing.document.status()
        XCTAssertFalse(status.canUndo)
        await fixture.session.shutdown()
    }

    func testTerrainBrushPreviewImmediateAndOneUndoKeepEntitiesAndNBT() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.brushModel.pointerTool = .terrain
        editing.brushModel.terrainOperation = .raise
        editing.brushModel.brushRadius = 0
        editing.brushModel.terrainAmount = 2
        editing.brushModel.applyImmediately = false
        let ray = fixture.ray(10.5)
        let point = BlockPosition(x: 10, y: 2, z: 2)
        editing.beginStroke(ray)
        editing.sampleStroke(ray)
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        let unchanged = try await editing.document.column(point.column)
        XCTAssertEqual(unchanged?.sections[0]?.state(10, 2, 2), BlockState.air)
        editing.apply()
        await editing.waitForAction()
        let raised = try await editing.document.column(point.column)
        XCTAssertEqual(raised?.sections[0]?.state(10, 2, 2).name, "minecraft:stone")
        XCTAssertEqual(raised?.entities.count, 2)
        XCTAssertEqual(raised?.blockEntities.first?.data["CustomChest"], .long(99))
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(point.column)
        XCTAssertEqual(restored?.sections[0]?.state(10, 2, 2), BlockState.air)
        editing.brushModel.applyImmediately = true
        editing.beginStroke(ray)
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.waitForAction()
        for _ in 0..<20 where editing.preview != nil {
            await Task.yield()
            await editing.waitForAction()
        }
        let immediate = try await editing.document.column(point.column)
        XCTAssertEqual(immediate?.sections[0]?.state(10, 2, 2).name, "minecraft:stone")
        XCTAssertNil(editing.preview)
        await fixture.session.shutdown()
    }

    func testCreateEntitiesAndItemsKeepsExistingDataWithGhostImmediateUndoAndSave() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let address = ColumnAddress(x: 0, z: 0)
        editing.setApplyImmediately(false)
        editing.createEntity(EntityCreation(kind: .item, identifier: "minecraft:diamond", count: 7), at: SIMD3(2.2, 1, 2.3))
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        let before = try await editing.document.column(address)
        XCTAssertEqual(before?.entities.count, 2)
        XCTAssertTrue(fixture.session.cancelGhost())
        editing.createEntity(EntityCreation(identifier: "minecraft:pig", nbt: "{CustomPig:12L}"), at: SIMD3(2.2, 1, 2.3))
        await editing.waitForAction()
        editing.apply()
        await editing.waitForAction()
        let added = try await editing.document.column(address)
        XCTAssertEqual(added?.entities.count, 3)
        XCTAssertEqual(added?.entities.first(where: { $0.id == "minecraft:pig" })?.data["CustomPig"], .long(12))
        XCTAssertEqual(added?.blockEntities.first?.data["CustomChest"], .long(99))
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(address)
        XCTAssertEqual(restored?.entities.count, 2)
        editing.brushModel.applyImmediately = true
        editing.createEntity(EntityCreation(kind: .item, identifier: "minecraft:diamond", count: 7), at: SIMD3(20.2, 1, 2.3))
        await editing.waitForAction()
        for _ in 0..<20 where editing.preview != nil {
            await Task.yield()
            await editing.waitForAction()
        }
        XCTAssertNil(editing.preview)
        try await editing.saveAccepted()
        let reopened = try StructureFormat.read(fixture.file)
        XCTAssertEqual(reopened.entities?.count, 3)
        let item = try XCTUnwrap(reopened.entities?.first { $0["id"]?.text == "minecraft:item" })
        XCTAssertEqual(item["Item"]?["count"], .int(7))
        XCTAssertEqual(try EntityTree.position(item), SIMD3(20.2, 1, 2.3))
        XCTAssertEqual(reopened.objects.first?.data["CustomChest"], .long(99))
        await fixture.session.shutdown()
    }

    func testFoliageCleanupRespectsSelectionAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let document = editing.document
        let point = BlockPosition(x: 10, y: 1, z: 2)
        let other = BlockPosition(x: 11, y: 1, z: 2)
        let leaves = BlockState(name: "minecraft:oak_leaves", properties: [:])
        _ = try await document.fill(BlockSelection(point, other), with: leaves, id: UUID())
        editing.select(BlockSelection(point, point))
        editing.removeFoliage()
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        editing.apply()
        await editing.waitForAction()
        let cleared = try await document.column(point.column)
        XCTAssertEqual(cleared?.sections[0]?.state(10, 1, 2), BlockState.air)
        XCTAssertEqual(cleared?.sections[0]?.state(11, 1, 2), leaves)
        XCTAssertEqual(cleared?.entities.count, 2)
        editing.undo()
        await editing.waitForAction()
        let restored = try await document.column(point.column)
        XCTAssertEqual(restored?.sections[0]?.state(10, 1, 2), leaves)
        await fixture.session.shutdown()
    }
}

@MainActor final class EditorFeedbackFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let session: DocumentSession
    let value: BlockClipboard
    let file: URL

    init(
        mode: DiagnosticMode = .normal, entityID: String = "minecraft:cow", size: SIMD3<Int> = SIMD3(32, 8, 8), floorHeight: Int = 1,
        jigsawGenerator: JigsawWorkspace.Generator? = nil
    ) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        file = root.appendingPathComponent("source.nbt")
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for i in 0..<(size.x * size.z * floorHeight) { indices[i] = 1 }
        let entities = (0..<2).map { index in
            NBT.compound([
                "id": .string(entityID), "UUID": .ints([1, 2, 3, Int32(index)]), "CustomCow": .long(42),
                "Pos": .list(type: 6, [.double(2.1 + Double(index) * 0.7), .double(1), .double(2.5)]),
            ])
        }
        let p = BlockPosition(x: 5, y: 1, z: 5)
        indices[p.x + p.z * size.x + p.y * size.x * size.z] = 2
        value = BlockClipboard(
            dataVersion: 3955, size: size,
            palette: [BlockState.air, BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:chest", properties: [:])],
            indices: indices,
            objects: [
                BlockEntity(
                    position: p,
                    data: .compound([
                        "id": .string("minecraft:chest"), "x": .int(5), "y": .int(1), "z": .int(5), "CustomChest": .long(99), "Items": .list(type: 10, []),
                    ]))
            ], entities: entities)
        try StructureFormat.write(value, to: file)
        let options = try LaunchOptions(["--no-cache", "--logs", root.appendingPathComponent("drafts").path, "--diagnostics", mode.rawValue])
        let application = AppSession(options: options, preferences: WorkspacePreferences(), issues: nil, jigsawGenerator: jigsawGenerator)
        session = DocumentSession(options: options, application: application)
    }

    func open() async {
        do {
            let materials = try await Task.detached { try TestResources.materials() }.value
            session.open(file, preparedMaterials: materials)
            await session.waitForOpening()
        } catch { XCTFail("Unable to prepare test resources: \(error)") }
    }
    func ray(_ x: Double) -> BlockRay { BlockRay(origin: SIMD3(x, 5, 2.5), direction: SIMD3(0, -1, 0)) }
    func sourceEntities() throws -> [WorldEntity] {
        try WorldEntity.read(.list(type: 10, value.entities ?? []), dataVersion: value.dataVersion)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}
