import AppKit
import Document
import Editing
import Formats
import Inspection
import Meshing
import PixelUI
import RenderStyle
import SwiftUI
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EntityGroupWorkflowTests: XCTestCase {
    private func entity(_ id: Int, x: Double, y: Double = 2.25, z: Double = 2.5, kind: String = "sheep", passengers: [NBT] = []) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + kind), "UUID": .ints([0, 0, 0, Int32(id)]),
            "Pos": .list(type: 6, [.double(x), .double(y), .double(z)]),
            "Rotation": .list(type: 5, [.float(27), .float(9)]), "Health": .float(13),
            "Foreign": .compound(["Long": .long(7), "Short": .short(3), "Empty": .list(type: 10, [])]),
        ]
        if !passengers.isEmpty { fields["Passengers"] = .list(type: 10, passengers) }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)]), dataVersion: 3955).first)
    }

    private func contents(_ document: WorldDocument, bounds: BlockSelection) async throws -> BlockClipboard {
        try await document.readSelection(bounds)
    }

    private func indexed(_ value: BlockClipboard) throws -> [EntityIdentity: NBT] {
        try XCTUnwrap(EntityIdentity.indexed(value.entities ?? []))
    }

    func testSearchAcrossPagesMovesOnlyMarkedEntitiesWithOneUndoAndSaveReopen() async throws {
        let passenger = try entity(1001, x: 0.5, kind: "chicken")
        let sheep = try (0..<72).map { index in
            try entity(
                index + 1, x: Double(index % 8) + 0.5, z: Double(index / 8) + 2.5,
                passengers: index == 0 ? [passenger.data] : [])
        }
        let neighbour = try entity(1002, x: 2.75, kind: "pig")
        let fixture = try ScenarioFixture(size: SIMD3(48, 16, 16), entities: sheep.map(\.data) + [neighbour.data])
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        let search = editing.search
        let originalFile = try Data(contentsOf: fixture.file)
        search.kind = .creatures
        search.text = "sheep"
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total, 72)
        for match in search.rows.prefix(20) { search.toggleMark(match) }
        let excluded = Array(search.rows.prefix(2))
        for match in excluded { search.toggleMark(match) }
        search.turnPage(1)
        search.toggleMark(try XCTUnwrap(search.rows.first))
        search.turnPage(-1)
        XCTAssertEqual(search.marked.count, 19)
        let selected = search.markedEntities
        try await editing.selectEntities(selected)
        XCTAssertNil(editing.selection)
        XCTAssertNil(editing.selectionRequest)
        XCTAssertEqual(editing.selectedGroup?.entities, selected)
        XCTAssertTrue(EditorCommand.delete.enabled(in: editing))
        let original = try await contents(document, bounds: fixture.value.selection(at: .zero))
        let group = try XCTUnwrap(editing.selectedGroup)
        let delta = SIMD3(16, 1, 0)
        editing.moveEntityGroup(to: group.bounds.lower + delta)
        editing.finishEntityGroupMove()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        let beforeApply = await document.status()
        XCTAssertFalse(beforeApply.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), originalFile)
        editing.apply()
        await editing.waitForAction()
        let moved = try await contents(document, bounds: fixture.value.selection(at: .zero))
        let expected = try group.moved(by: delta)
        let old = try indexed(original)
        let actual = try indexed(moved)
        let expectedMoved = try XCTUnwrap(EntityIdentity.indexed(expected.entities.map(\.data)))
        for (identity, node) in old { XCTAssertEqual(actual[identity], expectedMoved[identity] ?? node) }
        XCTAssertEqual(moved.indices, original.indices)
        XCTAssertEqual(moved.objects, original.objects)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertEqual(editing.selectedGroup, expected)
        let command = try XCTUnwrap(editing.statusModel.history.entries.first?.commandID)
        let inspection = try await document.inspectHistory(command)
        XCTAssertTrue(inspection.bounds.contains(group.bounds.lower))
        XCTAssertTrue(inspection.bounds.contains(expected.bounds.upper))
        XCTAssertEqual(try Data(contentsOf: fixture.file), originalFile)
        editing.undo()
        await editing.waitForAction()
        let undone = try await contents(document, bounds: fixture.value.selection(at: .zero))
        XCTAssertEqual(try indexed(undone), old)
        XCTAssertEqual(editing.selectedGroup, group)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedGroup, expected)
        _ = try await document.save()
        let reopened = try await fixture.document()
        let reopenedContents = try await contents(reopened, bounds: fixture.value.selection(at: .zero))
        XCTAssertEqual(try indexed(reopenedContents), actual)
        await editing.finish()
    }

    func testDeleteGroupAndUndoKeepUnmarkedEntitiesAndTypedPassengerData() async throws {
        let child = try entity(101, x: 1.5, kind: "chicken")
        let first = try entity(1, x: 1.5, passengers: [child.data])
        let second = try entity(2, x: 3.5)
        let neighbour = try entity(3, x: 2.5, kind: "pig")
        let fixture = try ScenarioFixture(size: SIMD3(16, 16, 16), entities: [first.data, second.data, neighbour.data])
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        let original = AsyncTestCheckpoint(try await contents(document, bounds: fixture.value.selection(at: .zero)))
        try await editing.selectEntities([first, second])
        editing.brushModel.applyImmediately = true
        editing.deleteSelection()
        await editing.waitForAction()
        let deleted = AsyncTestCheckpoint(try await contents(document, bounds: fixture.value.selection(at: .zero)))
        XCTAssertEqual(deleted.value.entities, [neighbour.data])
        XCTAssertEqual(deleted.value.indices, original.value.indices)
        XCTAssertNil(editing.selectedGroup)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = AsyncTestCheckpoint(try await contents(document, bounds: fixture.value.selection(at: .zero)))
        XCTAssertEqual(Set(try indexed(restored.value).keys), Set(try indexed(fixture.value).keys))
        XCTAssertEqual(try indexed(restored.value), try indexed(fixture.value))
        XCTAssertEqual(editing.selectedGroup?.entities, [first, second])
        await editing.finish()
    }

    func testGroupToggleAndImmediateMoveKeepLatestCoordinatesInOneHistoryStep() async throws {
        let first = try entity(1, x: 1.5)
        let second = try entity(2, x: 3.5)
        let fixture = try ScenarioFixture(size: SIMD3(32, 16, 16), entities: [first.data, second.data])
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        editing.select(first)
        try await editing.toggleEntitySelection(second)
        let group = AsyncTestCheckpoint(try XCTUnwrap(editing.selectedGroup))
        XCTAssertEqual(group.value.entities, [first, second])
        try await editing.toggleEntitySelection(second)
        XCTAssertEqual(editing.selectedGroup?.entities, [first])
        try await editing.toggleEntitySelection(second)
        editing.brushModel.applyImmediately = true
        let firstPosition = group.value.bounds.lower + SIMD3(16, 0, 0)
        editing.moveEntityGroup(to: firstPosition)
        let generation = editing.groupMoveWork.generation
        editing.moveEntityGroup(to: firstPosition)
        await editing.groupMoveWork.wait()
        editing.moveEntityGroup(to: firstPosition)
        XCTAssertEqual(editing.groupMoveWork.generation, generation)
        editing.moveEntityGroup(to: try XCTUnwrap(editing.groupMovePosition) + SIMD3(0, 2, 0))
        editing.moveEntityGroup(to: try XCTUnwrap(editing.groupMovePosition) + SIMD3(0, 0, 3))
        editing.finishEntityGroupMove()
        await editing.waitForAction()
        let expected = AsyncTestCheckpoint(try group.value.moved(by: SIMD3(16, 2, 3)))
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.selectedGroup, expected.value)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        let actual = AsyncTestCheckpoint(try await contents(document, bounds: fixture.value.selection(at: .zero)))
        XCTAssertEqual(try indexed(actual.value), EntityIdentity.indexed(expected.value.entities.map(\.data)))
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedGroup, group.value)
        await editing.finish()
    }

    func testInvalidGroupCoordinateKeepsTheLastPreviewAndNeverAcceptsItOnRelease() async throws {
        for immediate in [false, true] {
            let first = try entity(1, x: 1.5, y: 1)
            let second = try entity(2, x: 3.5, y: 3)
            let fixture = try ScenarioFixture(size: SIMD3(16, 8, 8), entities: [first.data, second.data])
            defer { fixture.remove() }
            let document = try await fixture.document()
            let editing = EditingSession(document: document) { _ in }
            try await editing.selectEntities([first, second])
            let original = try XCTUnwrap(editing.selectedGroup)
            let before = await document.snapshot()
            let history = await document.history()
            let up = SIMD3(0, 1, 0)
            let shown = try original.moved(by: up)
            editing.setApplyImmediately(immediate)
            editing.moveEntityGroup(to: shown.bounds.lower)
            await editing.waitForAction()
            await editing.previewWork.wait()
            let id = editing.previewHistoryID
            let generation = editing.presentedPreview?.generation
            XCTAssertEqual(editing.displayedGroup, shown)
            XCTAssertNotNil(editing.presentedPreview?.edit)

            editing.moveEntityGroup(to: shown.bounds.lower.replacing(.y, with: CoordinateLimits.height.upperBound - 1))
            editing.finishEntityGroupMove()
            await editing.waitForAction()
            await editing.previewWork.wait()

            XCTAssertEqual(editing.previewHistoryID, id)
            XCTAssertEqual(editing.presentedPreview?.generation, generation)
            XCTAssertEqual(editing.displayedGroup, shown)
            XCTAssertNil(editing.groupMovePosition)
            XCTAssertTrue(editing.canApplyPreview)
            XCTAssertNotNil(editing.statusModel.actionError)
            let rejected = await document.snapshot()
            let rejectedHistory = await document.history()
            XCTAssertEqual(rejected.revision, before.revision)
            XCTAssertEqual(rejected.entities, before.entities)
            XCTAssertEqual(rejectedHistory, history)

            let accepted: EntitySelection
            if immediate {
                accepted = try original.moved(by: SIMD3(0, 2, 0))
                editing.moveEntityGroup(to: accepted.bounds.lower)
                editing.finishEntityGroupMove()
            } else {
                accepted = shown
                editing.apply()
            }
            await editing.waitForAction()
            XCTAssertEqual(editing.selectedGroup, accepted)
            XCTAssertEqual(editing.statusModel.history.entries.count, 1)
            editing.undo()
            await editing.waitForAction()
            XCTAssertEqual(editing.selectedGroup, original)
            await editing.finish()
        }
    }

    func testGroupMoveCannotReplaceDeleteOrAnEditOfTheSameGroupData() async throws {
        let first = try entity(1, x: 1.5)
        let second = try entity(2, x: 3.5)
        let fixture = try ScenarioFixture(size: SIMD3(16, 8, 8), entities: [first.data, second.data])
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        try await editing.selectEntities([first, second])
        let group = try XCTUnwrap(editing.selectedGroup)
        let moved = try group.moved(by: SIMD3(2, 0, 0))
        editing.setApplyImmediately(false)
        for deleting in [true, false] {
            if deleting {
                editing.deleteSelection()
            } else {
                editing.replacePreview(.entityGroup(EntityGroupEdit(before: group, editingData: moved)), accepting: nil)
            }
            await editing.previewWork.wait()
            let id = editing.previewHistoryID
            let label = editing.preview?.label
            XCTAssertEqual(editing.groupMoveUnavailable, "Apply or cancel the current preview first")
            editing.moveEntityGroup(to: moved.bounds.lower)
            editing.finishEntityGroupMove()
            await editing.waitForAction()
            XCTAssertEqual(editing.previewHistoryID, id)
            XCTAssertEqual(editing.preview?.label, label)
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
            editing.cancel()
        }

        XCTAssertNil(editing.groupMoveUnavailable)
        editing.setApplyImmediately(true)
        editing.moveEntityGroup(to: moved.bounds.lower)
        editing.finishEntityGroupMove()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedGroup, moved)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedGroup, group)
        await editing.finish()
    }

    func testDistantEntitiesDoNotReadTheCuboidBetweenThemAndStaleGroupCannotPartlyApply() async throws {
        let first = try entity(1, x: 0.5)
        let second = try entity(2, x: 16_000_000.5)
        let columns = Dictionary(
            uniqueKeysWithValues: [first, second].map { entity in
                let address = ColumnAddress(x: Int(entity.position.x / 16), z: 0)
                return (address, ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity]))
            })
        let read = Mutex<Set<ColumnAddress>>([])
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-group")) { address in
            _ = read.withLock { $0.insert(address) }
            return columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let group = try await document.captureEntities([first, second])
        let target = try group.moved(by: SIMD3(1, 0, 0))
        _ = try await document.edit(EntityGroupEdit(before: group, after: target).edits(), label: "Move group", id: UUID())
        XCTAssertEqual(read.withLock { $0 }, Set(columns.keys))
        let moved = await document.snapshot()
        XCTAssertEqual(moved.pages.count, 0)
        _ = try await document.undo(id: UUID())
        let shifted = try EntitySelection([second]).moved(by: SIMD3(2, 0, 0))
        _ = try await document.edit(EntityGroupEdit(before: EntitySelection([second]), after: shifted).edits(), label: "Other edit", id: UUID())
        let before = await document.snapshot()
        let history = await document.history()
        do {
            _ = try await document.edit(EntityGroupEdit(before: group, after: target).edits(), label: "Stale group", id: UUID())
            XCTFail("Stale entity groups must fail atomically")
        } catch { XCTAssertTrue(error.localizedDescription.contains("selected entity changed"), error.localizedDescription) }
        let after = await document.snapshot()
        let afterHistory = await document.history()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.entities, before.entities)
        XCTAssertEqual(afterHistory.entries, history.entries)
    }

    func testFrameRejectsAGroupOutsideTheSceneRadiusBeforeReadingAndFramesANearGroup() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(16, 8, 16))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let origin = session.cameraPresentation
        let first = try entity(1, x: 0.5)
        let distant = try entity(2, x: 16_000_000.5)
        editing.selectionModel.selected = .init(group: try EntitySelection([first, distant]))
        session.frameSelection()
        XCTAssertNil(session.framing.task)
        XCTAssertEqual(session.cameraPresentation, origin)
        XCTAssertEqual(session.framingMessage, "The selected entities are too far apart to frame together.")
        let nearby = try entity(3, x: 3.5)
        editing.selectionModel.selected = .init(group: try EntitySelection([first, nearby]))
        session.frameSelection()
        XCTAssertNotNil(session.framing.task)
        await session.waitForFraming()
        XCTAssertNotEqual(session.camera.position, origin.position)
        XCTAssertNil(session.framingMessage)
        await session.shutdown()
    }

    func testGroupLimitAmbiguousPassengersAndCancelledMoveCannotChangeTheDocument() async throws {
        let entities = try (0...EntitySelection.limit).map { try entity($0 + 1, x: Double($0 % 8) + 0.5, z: Double($0 / 8) + 2.5) }
        XCTAssertThrowsError(try EntitySelection(entities))
        XCTAssertThrowsError(try EntitySelection([entities[0], entities[0]]))
        let parent = try entity(100, x: 1.5, passengers: [entities[0].data])
        XCTAssertThrowsError(try EntitySelection([parent, entities[0]]))
        let fixture = try ScenarioFixture(size: SIMD3(32, 16, 16), entities: entities.map(\.data))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        try await editing.selectEntities(Array(entities.prefix(20)))
        let before = await document.status()
        editing.moveEntityGroup(to: BlockPosition(x: 16, y: 2, z: 2))
        XCTAssertTrue(EditorCommand.cancel.enabled(in: editing))
        XCTAssertFalse(editing.canNavigateHistory)
        XCTAssertFalse(EditorCommand.apply.enabled(in: editing))
        XCTAssertTrue(EditorCommand.delete.disabledReason(in: editing)?.contains("Apply or cancel") == true)
        editing.finishEntityGroupMove()
        editing.cancel()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        let cancelled = await document.status()
        XCTAssertEqual(cancelled.revision, before.revision)
        XCTAssertEqual(editing.selectedGroup?.entities, Array(entities.prefix(20)))
        editing.moveEntityGroup(to: BlockPosition(x: 16, y: 2, z: 2))
        editing.choose(.zero, extending: false)
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.selectedGroup)
        XCTAssertEqual(editing.selection, BlockSelection(.zero, .zero))
        await editing.finish()
    }

    func testGroupPreviewMasksOnlyItsEntitiesAndDeletionUsesRemovalFaces() throws {
        let first = try entity(1, x: 1.5)
        let second = try entity(2, x: 3.5)
        let group = try EntitySelection([first, second])
        let moved = try group.moved(by: SIMD3(16, 0, 0))
        let preview = try EntityPreview.group(before: group.entities, after: moved.entities, materials: try TestResources.java1211Materials())
        XCTAssertFalse(preview.vertices.isEmpty)
        XCTAssertTrue(preview.replacedBlocks.isEmpty)
        let expected = try Set((group.entities + moved.entities).map { try EntityTree.digest($0.data) })
        XCTAssertEqual(preview.replacedEntities, expected)
        let removed = try EntityPreview.group(before: group.entities, after: [], materials: try TestResources.java1211Materials())
        XCTAssertFalse(removed.vertices.isEmpty)
        XCTAssertTrue(removed.vertices.allSatisfy { $0.texture.w == Float(RenderPreviewRemoved) })
        XCTAssertEqual(removed.replacedEntities, try Set(group.entities.map { try EntityTree.digest($0.data) }))
    }

    func testGroupControlsFitThePanelWithoutAWindow() async throws {
        let first = try entity(1, x: 1.5)
        let second = try entity(2, x: 3.5)
        let fixture = try ScenarioFixture(size: SIMD3(16, 16, 16), entities: [first.data, second.data])
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        try await editing.selectEntities([first, second])
        let session = DocumentSession(options: try LaunchOptions([]))
        for width: CGFloat in [288, 304, 320] {
            let host = NSHostingView(
                rootView: EntityGroupPanel(editing: editing, session: session).padding(8).foregroundStyle(Appearance.ink).background(Appearance.paper))
            host.frame = CGRect(x: 0, y: 0, width: width, height: 260)
            await waitForLayout(host)
            func fields(_ view: NSView) -> [NSTextField] {
                var result = (view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []
                for child in view.subviews { result += fields(child) }
                return result
            }
            let inputs = fields(host)
            XCTAssertEqual(inputs.count, 3)
            for input in inputs {
                let rect = input.convert(input.bounds, to: host)
                XCTAssertGreaterThan(rect.width, 20)
                XCTAssertTrue(host.bounds.insetBy(dx: -1, dy: -1).contains(rect), "\(width): \(rect)")
            }
            XCTAssertNil(host.window)
            if let output = ProcessInfo.processInfo.environment["STRUCTURA_ENTITY_GROUP_UI_OUTPUT"] {
                let directory = URL(fileURLWithPath: output)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: directory.appendingPathComponent("controls-\(Int(width)).png"))
            }
        }
        await session.shutdown()
        await editing.finish()
    }
}
