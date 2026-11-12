import Document
import Editing
import Formats
import MapsCore
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EditorInteractionHistoryTests: XCTestCase {
    func testSelectCornersEntitiesAndClearAreSeparateUndoStepsWithoutDirtyingTheSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = try Data(contentsOf: fixture.file)
        let revision = editing.documentRevision
        let initialSelection = editing.selectionModel.snapshot
        await settle(session)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty, editing.statusModel.history.entries.map(\.label).joined(separator: " | "))
        editing.choose(.init(x: 1, y: 1, z: 1), extending: false)
        await settle(session)
        let a = editing.selectionModel.snapshot
        editing.choose(.init(x: 4, y: 2, z: 3), extending: true)
        await settle(session)
        let ab = editing.selectionModel.snapshot
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities!)).first)
        editing.assignSelection(a: try BlockPosition.containing(entity.position), b: nil, entity: entity)
        await settle(session)
        let entitySelection = editing.selectionModel.snapshot
        editing.clear()
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.entries.count, 4)
        XCTAssertTrue(editing.statusModel.history.entries.allSatisfy { !$0.canInspect && !$0.countsBlocks })
        for snapshot in [entitySelection, ab, a] {
            editing.undo()
            await editing.waitForAction()
            await settle(session)
            XCTAssertEqual(editing.selectionModel.snapshot, snapshot)
        }
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectionModel.snapshot, initialSelection)
        editing.restoreHistory(to: 4)
        await editing.waitForAction()
        await settle(session)
        XCTAssertNil(editing.cornerA)
        XCTAssertEqual(editing.statusModel.history.cursor, 4)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testGestureAndFieldCommitCoalesceButCameraAndScrollingNeverCreateHistory() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        await settle(session)
        let recorder = try XCTUnwrap(session.interactionHistory)
        recorder.beginGesture()
        for x in 0..<200 {
            editing.choose(.init(x: x % 20, y: 1, z: 1), extending: false)
            recorder.flush()
        }
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty, editing.statusModel.history.entries.map(\.label).joined(separator: " | "))
        recorder.endGesture()
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        recorder.beginText()
        for filter in ["s", "st", "stone", "stone | dirt"] {
            editing.materialModel.filterExpression = filter
            await Task.yield()
        }
        recorder.endText()
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.entries.count, 2)
        for index in 0..<1000 {
            session.camera.position.x = Double(index)
            session.camera.yaw = Double(index) * 0.01
            session.maps.radius = Double(index + 1)
            session.maps.pinnedCenter = SIMD3(Double(index), 0, 0)
            session.wiki.scrollOffset = CGFloat(index)
        }
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.entries.count, 2)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.materialModel.filterExpression, "")
        XCTAssertEqual(session.camera.position.x, 999)
        await session.shutdown()
    }

    func testToolSettingsTabsCatalogAndViewOptionsRestoreAndBranchTogether() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        await settle(session)
        session.choosePointerTool(.erase)
        await settle(session)
        editing.brushModel.brushWidth = 13
        editing.brushModel.eraseCreatures = true
        await settle(session)
        let erase = editing.statusModel.history.cursor
        session.showWorkspace(.tools(.history))
        await settle(session)
        session.showScene(tool: .paint)
        session.paletteTab = .items
        await settle(session)
        let browser = try XCTUnwrap(session.paletteBrowsers[.items])
        browser.search = "diamond"
        browser.models = true
        await settle(session)
        session.viewOptions.surfaceGrid = true
        await settle(session)
        let count = editing.statusModel.history.entries.count
        editing.restoreHistory(to: erase)
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(editing.brushModel.pointerTool, .erase)
        XCTAssertEqual(editing.brushModel.brushWidth, 13)
        XCTAssertTrue(editing.brushModel.eraseCreatures)
        XCTAssertFalse(session.viewOptions.surfaceGrid)
        XCTAssertEqual(browser.search, "")
        editing.restoreHistory(to: count)
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(session.paletteTab, .items)
        XCTAssertEqual(browser.search, "diamond")
        XCTAssertTrue(browser.models)
        XCTAssertTrue(session.viewOptions.surfaceGrid)
        editing.undo()
        await editing.waitForAction()
        editing.brushModel.brushShape = .box
        await settle(session)
        XCTAssertFalse(editing.statusModel.canRedo)
        XCTAssertEqual(editing.statusModel.history.entries.count, count)
        await session.shutdown()
    }

    func testEditorAndWorldActionsInterleaveAndSavedMarkerFollowsWorldState() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        await settle(session)
        let initialSelection = editing.selectionModel.snapshot
        editing.choose(.init(x: 1, y: 1, z: 1), extending: false)
        await settle(session)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(point, point), with: .init(name: "minecraft:gold_block", properties: [:]), id: UUID())
        await editing.refreshStatus()
        await settle(session)
        editing.brushModel.brushWidth = 9
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.entries.count, 3)
        XCTAssertEqual(editing.statusModel.history.savedCursor, 0)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.brushModel.brushWidth, 1)
        XCTAssertTrue(editing.statusModel.isDirty)
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertNotNil(editing.cornerA)
        XCTAssertEqual(editing.statusModel.history.cursor, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectionModel.snapshot, initialSelection)
        editing.restoreHistory(to: 3)
        await editing.waitForAction()
        await settle(session)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(editing.brushModel.brushWidth, 9)
        XCTAssertEqual(editing.statusModel.history.cursor, 3)
        await session.shutdown()
    }

    func testTransformPreviewUsesTheSameHistoryAndSurvivesUndoApply() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        editing.select(BlockSelection(.zero, .init(x: 2, y: 1, z: 1)))
        await settle(session)
        let start = editing.statusModel.history.cursor
        editing.blockTransform.move(.init(x: 4, y: 0, z: 0), in: editing)
        editing.blockTransform.finish(in: editing, immediately: false)
        await settle(session)
        let moved = try XCTUnwrap(editing.preview?.placement?.origin)
        editing.blockTransform.turn(around: .y, quarters: 1, in: editing)
        editing.blockTransform.finish(in: editing, immediately: false)
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.cursor, start + 2)
        let transformed = editing.blockTransform.checkpoint
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(editing.preview?.placement?.origin, moved)
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertNil(editing.preview)
        editing.restoreHistory(to: start + 2)
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(editing.blockTransform.checkpoint, transformed)
        editing.apply()
        await editing.waitForAction()
        await settle(session)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.statusModel.history.cursor, start + 3)
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(editing.blockTransform.checkpoint, transformed)
        XCTAssertTrue(editing.canApplyPreview)
        editing.redo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testUndoOnlySettingsKeepsIndependentLaterChangesAndClearRebasesRecording() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        await settle(session)
        editing.brushModel.brushWidth = 7
        await settle(session)
        let entry = try XCTUnwrap(editing.statusModel.history.entries.last)
        session.viewOptions.sectionGrid = true
        await settle(session)
        editing.undoOnlyHistory(entry)
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(editing.brushModel.brushWidth, 1)
        XCTAssertTrue(session.viewOptions.sectionGrid)
        XCTAssertEqual(editing.statusModel.history.entries.count, 3)
        editing.clearHistory(editing.statusModel.history)
        await editing.waitForAction()
        await settle(session)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty, editing.statusModel.history.entries.map(\.label).joined(separator: " | "))
        XCTAssertTrue(session.viewOptions.sectionGrid)
        editing.brushModel.brushWidth = 17
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.brushModel.brushWidth, 1)
        await session.shutdown()
    }

    func testCancellingUndoAndClearKeepsHistoryAndAllowsUndoRedo() async throws {
        for clearing in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let point = BlockPosition(x: 1, y: 1, z: 1)
            _ = try await editing.document.fill(
                BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
            await editing.refreshStatus()
            await settle(session)
            let history = editing.statusModel.history
            let before = await editing.document.snapshot()
            if clearing { editing.clearHistory(history) } else { editing.undo() }
            XCTAssertTrue(editing.busy)
            editing.cancel()
            await editing.waitForAction()
            XCTAssertFalse(editing.busy)
            XCTAssertEqual(editing.statusModel.message, clearing ? "History clearing cancelled" : "History navigation cancelled")
            XCTAssertEqual(editing.statusModel.history, history)
            XCTAssertTrue(editing.statusModel.isDirty)
            let cancelled = await editing.document.snapshot()
            XCTAssertEqual(cancelled.stateDigest, before.stateDigest)
            editing.undo()
            await editing.waitForAction()
            XCTAssertTrue(editing.statusModel.canRedo)
            XCTAssertFalse(editing.statusModel.isDirty)
            editing.redo()
            await editing.waitForAction()
            XCTAssertTrue(editing.statusModel.canUndo)
            let redone = await editing.document.snapshot()
            XCTAssertEqual(redone.stateDigest, before.stateDigest)
            await session.shutdown()
        }
    }

    func testDataTabsRawNBTAndUnacceptedInventoryInputUseTheSameUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForDataChange()
        session.openDataEditor()
        await settle(session)
        let initial = editing.statusModel.history.cursor
        session.updateDataContext(tab: .inventory)
        await settle(session)
        session.updateDataContext(tab: .nbt)
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.cursor, initial + 2)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(session.dataEditor?.tab, .inventory)
        editing.redo()
        await editing.waitForAction()
        let text = editing.objectModel.objectNBT
        XCTAssertFalse(text.isEmpty)
        editing.objectModel.objectNBT = text.replacingOccurrences(of: "99L", with: "100L")
        if editing.objectModel.objectNBT == text { editing.objectModel.objectNBT = text + " " }
        let changed = editing.objectModel.objectNBT
        await settle(session)
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(editing.objectModel.objectNBT, text)
        editing.redo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(editing.objectModel.objectNBT, changed)
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        let draft = try XCTUnwrap(editing.objectModel.drafts.current(.block(point)))
        let input = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        input.choose(2, entries: [:])
        await settle(session)
        let slot = editing.statusModel.history.cursor
        input.item = "minecraft:diamond"
        input.countText = "3"
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.cursor, slot + 1)
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        let restored = try XCTUnwrap(editing.objectModel.drafts.current(.block(point))).inventory.editor(key: "Items", path: [], dataVersion: 3955)
        XCTAssertEqual(restored.selected, 2)
        XCTAssertEqual(restored.item, "")
        editing.redo()
        await editing.waitForAction()
        await settle(session)
        let redone = try XCTUnwrap(editing.objectModel.drafts.current(.block(point))).inventory.editor(key: "Items", path: [], dataVersion: 3955)
        XCTAssertEqual(redone.item, "minecraft:diamond")
        XCTAssertEqual(redone.countText, "3")
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testHistoryBudgetAndPlayerDraftProjectionKeepTravelAtomic() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let document = try XCTUnwrap(fixture.session.editing).document
        let history = EditingHistory()
        var text = "A"
        history.recordPlayer("Move player", identity: "player", before: "A", after: "B", snapshot: { text }) { text = $0 ? "B" : "A" }
        text = "B"
        let content = try XCTUnwrap(history.currentContentCommand)
        func change(_ before: String, _ after: String, bytes: Int = 512) -> EditorHistoryChange {
            EditorHistoryChange(
                key: "player.input", label: "Edit player input", before: before, after: after, estimatedBytes: bytes,
                read: { text }, write: { text = $0 }, playerTexts: { ["player": $0] })
        }
        history.recordEditorState([change("A", "B")], for: content)
        text = "C"
        XCTAssertTrue(history.recordEditor([change("B", "C")]))
        try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("Editor history touched the world") }
        XCTAssertEqual(text, "A")
        try await history.travel(to: 2, document: document, id: UUID()) { _ in XCTFail("Editor history touched the world") }
        XCTAssertEqual(text, "C")
        text = "external"
        do {
            try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("A rejected move touched the world") }
            XCTFail("An unrecorded external change was accepted")
        } catch {
            XCTAssertEqual(history.cursor, 2)
            XCTAssertEqual(text, "external")
        }
        history.reset(to: DocumentHistory())
        for (before, after) in [("external", "D"), ("D", "E"), ("E", "F")] {
            text = after
            XCTAssertTrue(history.recordEditor([change(before, after, bytes: 150 << 20)]))
        }
        XCTAssertEqual(history.presentation.entries.count, 1)
        XCTAssertEqual(history.cursor, 1)
        XCTAssertFalse(history.recordEditor([change("F", "G", bytes: (256 << 20) + 1)]))
        XCTAssertFalse(history.recordEditorState([change("F", "G")], for: UUID()))
        XCTAssertEqual(history.presentation.entries.count, 1)
        try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("Editor history touched the world") }
        XCTAssertEqual(text, "E")
        var setting = 1
        history.reset(to: DocumentHistory())
        let regular = EditorHistoryChange(key: "setting", label: "Setting", before: 0, after: 1, read: { setting }, write: { setting = $0 })
        text = "draft"
        XCTAssertTrue(history.recordEditor([regular, change("E", "draft")]))
        history.discardPlayerActions()
        XCTAssertEqual(history.presentation.entries.count, 1)
        try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("Reload pruning touched the world") }
        XCTAssertEqual(setting, 0)
        XCTAssertEqual(text, "draft")
        history.reset(to: DocumentHistory())
        history.recordPlayer("Unavailable player", identity: "player", before: "A", after: "B", snapshot: { nil }, available: { false }) { _ in
            XCTFail("An unavailable player was changed")
        }
        text = "C"
        XCTAssertTrue(history.recordEditor([change("B", "C")]))
        do {
            try await history.travel(to: 0, document: document, id: UUID()) { _ in XCTFail("An unavailable player touched the world") }
            XCTFail("Unavailable source accepted")
        } catch {
            XCTAssertEqual(history.cursor, 2)
            XCTAssertEqual(text, "C")
        }
        history.reset(to: DocumentHistory())
        var entities = fixture.value.entities!
        guard case .compound(var fields) = entities[0] else { return XCTFail("Fixture entity") }
        fields["HistoryPayload"] = .bytes(Data(repeating: 0, count: 1 << 20))
        entities[0] = .compound(fields)
        let model = EditingSelectionModel()
        model.selected = EditingSelectionState(a: .zero, entity: try XCTUnwrap(WorldEntity.read(.list(type: 10, entities)).first))
        let selection = model.snapshot
        var entries: [HistoryEntry] = []
        for index in 1...140 {
            entries.append(HistoryEntry(index: index, label: "Fill", changedBlocks: 1, commandID: UUID()))
            history.reconcile(DocumentHistory(entries: entries, cursor: index, savedCursor: 0))
            XCTAssertTrue(history.recordSelection(before: selection, after: selection) { _ in })
        }
        XCTAssertLessThan(history.presentation.entries.count, entries.count)
        XCTAssertEqual(history.cursor, history.presentation.entries.count)
        await fixture.session.shutdown()
    }

    func testFollowingTheCursorAfterATransformDoesNotLogEveryPose() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(BlockSelection(.zero, .init(x: 2, y: 1, z: 1)))
        editing.blockTransform.move(.init(x: 4, y: 0, z: 0), in: editing)
        editing.blockTransform.finish(in: editing, immediately: false)
        await settle(session)
        XCTAssertTrue(editing.blockTransform.active)
        editing.setFollowsCursor(true)
        await settle(session)
        let count = editing.statusModel.history.entries.count
        for x in 8..<18 {
            editing.trackPlacement(fixture.ray(Double(x) + 0.5))
            await editing.placement.waitForTracking()
            await settle(session)
        }
        XCTAssertEqual(editing.statusModel.history.entries.count, count)
        XCTAssertTrue(editing.placement.followsCursor)
        await session.shutdown()
    }

    func testInspectorSearchWikiAndPlaybackAreDiscreteAndUndoable() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        await settle(session)
        session.openSelectionInspector(.info)
        await settle(session)
        session.openSelectionInspector(.textures)
        await settle(session)
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(session.selectionInspectorPage, .info)
        editing.search.text = "minecraft:chest"
        editing.search.includesPlayers = true
        await settle(session)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.search.text, "")
        XCTAssertFalse(editing.search.includesPlayers)
        let wiki = session.wiki.navigation
        session.wiki.open(articleID: "minecraft:stone")
        await settle(session)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(session.wiki.navigation, wiki)
        session.modelPlayback.select(.idle)
        session.effectPlayback.toggle()
        await settle(session)
        let count = editing.statusModel.history.entries.count
        for tick in 0..<1000 {
            _ = session.modelPlayback.time(at: Double(tick))
            _ = session.effectPlayback.time(at: Double(tick))
        }
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.entries.count, count)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(session.modelPlayback.clip, .still)
        XCTAssertFalse(session.effectPlayback.paused)
        await session.shutdown()
    }

    func testReplacingTheDocumentReleasesTheRecorderAndRejectsLateOldChanges() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let previous = try XCTUnwrap(session.editing)
        weak let recorder = session.interactionHistory
        previous.brushModel.brushWidth = 9
        await settle(session)
        session.open(fixture.file, preparedMaterials: previous.exportMaterials)
        await session.waitForOpening()
        await settle(session)
        let current = try XCTUnwrap(session.editing)
        XCTAssertFalse(current === previous)
        XCTAssertNil(recorder)
        XCTAssertTrue(previous.retired)
        previous.undo()
        await previous.waitForAction()
        previous.brushModel.brushWidth = 23
        await settle(session)
        XCTAssertTrue(current.statusModel.history.entries.isEmpty, current.statusModel.history.entries.map(\.label).joined(separator: " | "))
        XCTAssertEqual(current.brushModel.brushWidth, 1)
        await session.shutdown()
    }

    func testHistoryNavigationKeepsRedoAndInterruptedInputStillCommitsOneStep() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        await settle(session)
        session.openTools(.files)
        await settle(session)
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        session.openTools(.history)
        await settle(session)
        XCTAssertTrue(editing.statusModel.canRedo)
        session.closeTools()
        await settle(session)
        XCTAssertTrue(editing.statusModel.canRedo)
        editing.redo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(session.toolWorkspace, .files)
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertNil(session.toolWorkspace)
        let recorder = try XCTUnwrap(session.interactionHistory)
        let count = editing.statusModel.history.cursor
        recorder.beginGesture()
        editing.brushModel.brushHeight = 3
        recorder.finishInput()
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.cursor, count + 1)
        XCTAssertFalse(editing.statusModel.canRedo)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.brushModel.brushHeight, 1)
        await session.shutdown()
    }

    func testUndoApplyRestoresAnApplicableNBTPreviewWithItsInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForDataChange()
        await settle(session)
        let original = try Data(contentsOf: fixture.file)
        let changed = try NBTPath("CustomChest").replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .long(123))
        editing.objectModel.objectNBT = try SNBT.encode(changed)
        await settle(session)
        editing.proposeNBT()
        await settle(session)
        XCTAssertNotNil(editing.pendingNBTDraft)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.apply()
        await settle(session)
        XCTAssertNil(editing.preview)
        editing.undo()
        await editing.waitForAction()
        await settle(session)
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"], .long(123))
        editing.apply()
        await settle(session)
        let read = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(read.value.objects.first?.data["CustomChest"], .long(123))
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testRealPlayerInputAndPendingSlotInterleaveWithPlayerActionsWithoutWriting() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let players = session.players
        players.world = scenario.player.world
        await players.reload()
        _ = await players.choose(scenario.player.id)
        await settle(session)
        let start = editing.statusModel.history.cursor
        let before = players.text
        let value = try NBTPath("CustomPlayer").replacing(in: SNBT.decode(before), with: .long(77))
        let after = try SNBT.encode(value)
        session.dataWork.accept { _ in
            players.text = after
            await session.recordPlayerChange(player: scenario.player, before: before, after: after, editing: editing, beforeValue: scenario.player.player)
        }
        await session.waitForDataAcceptance()
        await settle(session)
        XCTAssertEqual(editing.statusModel.history.cursor, start + 1)
        let typed = after + " "
        players.text = typed
        await settle(session)
        let input = players.inventoryInput(for: scenario.player.id).editor(key: "Inventory", path: [], dataVersion: 3955)
        input.item = "minecraft:diamond"
        input.countText = "7"
        await settle(session)
        let end = editing.statusModel.history.cursor
        XCTAssertEqual(end, start + 3)
        XCTAssertTrue(players.hasPendingInput(for: scenario.player.id))
        editing.restoreHistory(to: start)
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(players.text, before, editing.statusModel.message + " · " + editing.statusModel.history.entries.map(\.label).joined(separator: " | "))
        XCTAssertFalse(players.hasPendingInput(for: scenario.player.id))
        XCTAssertEqual(editing.statusModel.history.cursor, start, editing.statusModel.message)
        editing.restoreHistory(to: end)
        await editing.waitForAction()
        await settle(session)
        XCTAssertEqual(players.text, typed)
        XCTAssertTrue(players.hasPendingInput(for: scenario.player.id))
        XCTAssertEqual(editing.statusModel.history.cursor, end)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        let recorder = try XCTUnwrap(session.interactionHistory)
        recorder.beginSourceRead()
        editing.brushModel.brushWidth = 9
        _ = await players.reload(discardingDrafts: true)
        editing.editHistory.discardPlayerActions()
        editing.updateHistoryStatus()
        recorder.endSourceRead()
        await settle(session)
        XCTAssertEqual(players.text, before)
        XCTAssertFalse(players.hasPendingInput(for: scenario.player.id))
        XCTAssertEqual(editing.statusModel.history.entries.map(\.label), ["Brush size"])
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.brushModel.brushWidth, 1)
        await session.shutdown()
    }

    private func settle(_ session: DocumentSession) async {
        guard let editing = session.editing else { return }
        await editing.waitForSelection()
        await editing.waitForAction()
        await editing.previewWork.wait()
        await editing.rotationWork.wait()
        for _ in 0..<4 { await Task.yield() }
        session.interactionHistory?.flush()
    }
}
