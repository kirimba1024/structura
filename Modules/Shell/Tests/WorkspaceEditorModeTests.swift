import AppKit
import Editing
import Meshing
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorkspaceEditorModeTests: XCTestCase {
    func testReplacingTheViewportKeepsFlightPointerReleaseBoundToTheCurrentView() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.startSelecting()
        let frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
        let window = ModeTestWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let container = NSView(frame: frame)
        window.contentView = container
        defer {
            window.contentView = nil
            window.close()
        }
        let previous = MetalViewport(session: session)
        previous.frame = frame
        container.addSubview(previous)
        window.makeFirstResponder(previous)
        session.chooseFly()
        XCTAssertTrue(previous.captured)
        let current = MetalViewport(session: session)
        current.frame = frame
        container.addSubview(current)
        XCTAssertFalse(previous.captured)
        previous.removeFromSuperview()
        window.makeFirstResponder(current)
        session.chooseFly()
        previous.updateInput(modifiers: [])
        XCTAssertTrue(session.lookMode)
        XCTAssertTrue(current.captured)
        session.toggleMap()
        XCTAssertTrue(session.maps.shown)
        XCTAssertEqual(current.frameActivity, .paused)
        XCTAssertFalse(current.captured)
        session.toggleMap()
        XCTAssertTrue(session.lookMode)
        XCTAssertTrue(current.captured)
        session.camera.keys.insert(ViewportKey.w)
        current.removeFromSuperview()
        XCTAssertFalse(current.captured)
        XCTAssertFalse(session.input.active)
        XCTAssertTrue(session.camera.keys.isEmpty)
        await session.shutdown()
    }

    func testOpeningTheMapReleasesTheFlightPointerWithoutAnotherSceneFrame() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let (window, viewport) = viewport(in: session)
        defer {
            window.contentView = nil
            window.close()
        }
        let mapKey = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                windowNumber: window.windowNumber, context: nil, characters: "m", charactersIgnoringModifiers: "m", isARepeat: false, keyCode: ViewportKey.map))
        for keyboard in [true, false, true] {
            session.chooseFly()
            viewport.updateInput(modifiers: [])
            XCTAssertTrue(session.lookMode)
            XCTAssertTrue(viewport.captured)
            session.camera.keys.insert(ViewportKey.w)
            session.camera.inputAt = 1
            if keyboard { XCTAssertTrue(viewport.handleWorkspaceKey(with: mapKey)) } else { session.openMap(.top) }
            XCTAssertTrue(session.maps.shown)
            XCTAssertEqual(viewport.frameActivity, .paused)
            XCTAssertFalse(viewport.captured)
            XCTAssertFalse(session.input.active)
            XCTAssertTrue(session.input.prefersLook)
            XCTAssertTrue(session.camera.keys.isEmpty)
            XCTAssertNil(session.camera.inputAt)
            XCTAssertTrue(viewport.handleWorkspaceKey(with: mapKey))
            XCTAssertTrue(session.showsScene)
            XCTAssertTrue(session.lookMode)
            XCTAssertTrue(viewport.captured)
            session.startSelecting()
            XCTAssertFalse(viewport.captured)
        }
        await session.shutdown()
    }

    func testObjectCatalogClicksCannotSelectTheSceneOrLeavePaint() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selected = BlockSelection(.zero, .init(x: 7, y: 0, z: 7))
        editing.select(selected)
        let (window, viewport) = viewport(in: session)
        defer {
            window.contentView = nil
            window.close()
        }
        let revision = await editing.document.revision
        session.choosePointerTool(.paint)
        for tab in [ScenePaletteTab.entities, .items, .effects] {
            session.choosePaletteTab(tab)
            XCTAssertEqual(session.editorMode, .paint)
            XCTAssertEqual(editing.brushModel.pointerTool, .paint)
            XCTAssertFalse(session.canPickScene)
            XCTAssertFalse(session.canBrushScene)
            session.pickTarget(fixture.ray(1.5), extending: false)
            session.hover(fixture.ray(1.5))
            viewport.mouseDown(with: try mouse(.leftMouseDown, in: window))
            viewport.mouseUp(with: try mouse(.leftMouseUp, in: window))
            await editing.waitForSelection()
            await session.inspection.waitUntilIdle()
            XCTAssertEqual(editing.selection, selected)
            XCTAssertEqual(session.editorMode, .paint)
            XCTAssertTrue(session.paintCatalogShown)
            XCTAssertNil(editing.brushHoverPoint)
            XCTAssertFalse(editing.brushModel.strokeActive)
            XCTAssertNil(editing.preview)
        }
        session.choosePointerTool(.select)
        session.pickTarget(fixture.ray(1.5), extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selection, BlockSelection(.init(x: 1, y: 0, z: 2), .init(x: 1, y: 0, z: 2)))
        let after = await editing.document.revision
        let history = await editing.document.history()
        XCTAssertEqual(after, revision)
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testEveryWorldToolTransitionHasOneActiveToolAndOneInputRoute() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let modes: [WorkspaceEditorMode] = [.select, .paint, .terrain, .erase, .search, .wiki]
        func choose(_ mode: WorkspaceEditorMode) async {
            let active = session.workshop.activeEditor ?? session
            guard active.canChangeEditorMode else { return }
            switch mode {
            case .select: active.choosePointerTool(.select)
            case .paint: active.choosePointerTool(.paint)
            case .terrain: active.choosePointerTool(.terrain)
            case .erase: active.choosePointerTool(.erase)
            case .search: active.openSearch()
            case .jigsaw: active.showJigsaw()
            case .wiki: active.openWiki()
            }
        }
        for from in modes {
            for to in modes {
                await choose(from)
                await choose(to)
                let active = session.workshop.activeEditor ?? session
                XCTAssertEqual(active.editorMode, to, "\(from) → \(to)")
                XCTAssertEqual(active.selectedPointerTool, active.editing?.brushModel.pointerTool)
                XCTAssertEqual(modes.filter { active.editorMode == $0 }, [to])
                XCTAssertEqual(active.canPickScene, to == .select || to == .wiki || to == .search)
                XCTAssertFalse(active.isIsolatedWorkspace)
                XCTAssertEqual(active.canBrushScene, to == .paint || to == .terrain || to == .erase)
                XCTAssertEqual(active.paintCatalogShown, to == .paint)
                let revision = active.sceneInputRevision
                await choose(to)
                XCTAssertEqual(active.sceneInputRevision, revision, "The active tab must not restart its input")
            }
        }
        for from in modes {
            await choose(from)
            let active = session.workshop.activeEditor ?? session
            active.sheet = .goTo
            for to in modes {
                await choose(to)
                XCTAssertEqual(active.editorMode, from)
            }
            active.choosePaletteTab(.items)
            XCTAssertEqual(active.editorMode, from)
            XCTAssertEqual(active.paletteTab, .blocks)
            active.sheet = nil
        }
        await session.shutdown()
    }

    func testJigsawToWikiAndSearchKeepTabFlightAndPickingWithoutClosingTheSidebar() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let (window, viewport) = viewport(in: session)
        defer {
            window.contentView = nil
            window.close()
        }
        for wiki in [true, false] {
            session.showJigsaw()
            if wiki { session.openWiki() } else { session.openSearch() }
            let mode: WorkspaceEditorMode = wiki ? .wiki : .search
            XCTAssertEqual(session.editorMode, mode)
            XCTAssertFalse(session.workshop.isJigsawRoom)
            XCTAssertTrue(session.acceptsSceneInput)
            XCTAssertTrue(session.canPickScene)
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                    windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
            session.startSelecting()
            viewport.updateInput()
            XCTAssertTrue(viewport.handleWorkspaceKey(with: event))
            XCTAssertTrue(session.input.prefersLook)
            XCTAssertEqual(session.editorMode, mode)
            XCTAssertFalse(viewport.handleWorkspaceKey(with: event, editingText: true))
            XCTAssertTrue(session.input.prefersLook)
            XCTAssertTrue(viewport.handleWorkspaceKey(with: event))
            XCTAssertTrue(session.cursorMode)
            XCTAssertEqual(session.editorMode, mode)
            session.pickTarget(fixture.ray(1.5), extending: false)
            await editing.waitForSelection()
            XCTAssertEqual(editing.cornerA, .init(x: 1, y: 0, z: 2))
            session.choosePointerTool(.select)
            XCTAssertEqual(session.editorMode, .select)
        }
        await session.shutdown()
    }

    func testChangingTabsRetiresAnIsolatedWorkspaceThatIsStillBeingPrepared() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(BlockSelection(.zero, .init(x: 2, y: 0, z: 2)))
        session.isolateSelection()
        session.choosePointerTool(.paint)
        await session.workshop.waitUntilReady()
        XCTAssertEqual(session.editorMode, .paint)
        XCTAssertNil(editing.isolation)
        XCTAssertNil(editing.isolatedTerrain)
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertNil(session.workshop.editor)
        XCTAssertFalse(editing.hasUnsavedChanges)
        await session.shutdown()
    }

    func testSwitchingToolsDiscardsOnlyTheUnfinishedPreviewOrStroke() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.retainClipboard(fixture.value)
        session.pasteClipboard()
        editing.setPlacementCoordinate(.x, to: 0)
        let origin = try XCTUnwrap(editing.preview?.placement?.origin)
        session.choosePointerTool(.paint)
        XCTAssertEqual(editing.preview?.placement?.origin, origin)
        XCTAssertFalse(editing.placement.followsCursor)
        session.choosePointerTool(.erase)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.placement.followsCursor)
        session.choosePointerTool(.paint)
        editing.setApplyImmediately(false)
        editing.beginStroke(fixture.ray(1.5))
        XCTAssertTrue(editing.brushModel.strokeActive)
        session.openSearch()
        editing.releaseStroke(fixture.ray(1.5))
        await editing.waitForStroke()
        await editing.waitForAction()
        XCTAssertEqual(session.editorMode, .search)
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertNil(editing.preview)
        let history = await editing.document.history()
        let revision = await editing.document.revision
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(revision, 0)
        await session.shutdown()
    }

    func testCopyPasteChoosesPaintAndMoveChoosesSelect() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selected = BlockSelection(.zero, .init(x: 2, y: 0, z: 2))
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        session.copySelection()
        await editing.waitForAction()
        session.pasteClipboard()
        XCTAssertEqual(session.editorMode, .paint)
        XCTAssertEqual(session.paletteTab, .entities)
        XCTAssertFalse(session.toolControlsShown)
        XCTAssertTrue(editing.isStamping)
        XCTAssertFalse(session.canBrushScene)
        XCTAssertEqual(editing.clipboard?.entities?.count, 1)
        XCTAssertEqual(editing.clipboard?.entities?.first?["id"], .string(entity.id))
        XCTAssertEqual(session.editorMode, .paint)
        WorkspaceToolCommand.pointer(.paint).perform(in: session)
        XCTAssertTrue(session.toolControlsShown)
        XCTAssertTrue(editing.isStamping)
        session.choosePointerTool(.select)
        XCTAssertFalse(editing.isStamping)
        editing.select(selected)
        session.copySelection(.move)
        XCTAssertEqual(session.editorMode, .select)
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview?.placement?.source)
        session.toggleMap()
        XCTAssertNil(session.editorMode)
        XCTAssertFalse(session.acceptsSceneInput)
        session.toggleMap()
        XCTAssertEqual(session.editorMode, .select)
        XCTAssertNotNil(editing.preview?.placement?.source)
        session.choosePointerTool(.erase)
        XCTAssertNil(editing.preview)
        session.pasteClipboard()
        XCTAssertEqual(session.paletteTab, .entities)
        XCTAssertFalse(session.toolControlsShown)
        XCTAssertTrue(editing.isStamping)
        session.choosePointerTool(.select)
        editing.select(selected)
        session.copySelection()
        await editing.waitForAction()
        session.pasteClipboard()
        XCTAssertEqual(session.editorMode, .paint)
        XCTAssertEqual(session.paletteTab, .blocks)
        XCTAssertFalse(session.toolControlsShown)
        XCTAssertFalse(session.canBrushScene)
        XCTAssertNil(editing.preview?.placement?.source)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNotNil(editing.paintClipboard)
        session.toggleMap()
        XCTAssertTrue(session.prepareMapSelection())
        session.toggleMap()
        XCTAssertEqual(session.editorMode, .select)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.isStamping)
        XCTAssertNotNil(editing.paintClipboard)
        session.choosePointerTool(.paint)
        XCTAssertTrue(editing.isStamping)
        await session.shutdown()
    }

    func testMountingTheWorkspaceAndReceivingAPlacementCannotNavigateOutOfTheMap() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        session.toggleMap()
        try editing.placeIndividual(fixture.value, stamping: true)
        let host = NSHostingView(rootView: WorkspaceView(session: session))
        host.frame = CGRect(x: 0, y: 0, width: 1040, height: 480)
        await waitForLayout(host)
        XCTAssertTrue(session.maps.shown)
        XCTAssertNil(session.editorMode)
        XCTAssertNil(session.selectedPointerTool)
        XCTAssertFalse(session.canPickScene)
        XCTAssertFalse(session.canBrushScene)
        session.toggleMap()
        XCTAssertEqual(session.editorMode, .paint)
        XCTAssertTrue(editing.isStamping)
        await session.shutdown()
    }

    func testPaintKeysAndLateHandlesCannotEditTheHiddenSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selected = BlockSelection(.zero, .init(x: 2, y: 0, z: 2))
        editing.select(selected)
        let (window, viewport) = viewport(in: session)
        defer {
            window.contentView = nil
            window.close()
        }
        viewport.gizmo.started?()
        viewport.selectionHandles.started?()
        session.choosePointerTool(.paint)
        for key in [ViewportKey.delete, ViewportKey.cornerA, ViewportKey.cornerB, ViewportKey.rotate] {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                    windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key))
            viewport.keyDown(with: event)
        }
        session.choosePointerTool(.select)
        viewport.gizmo.move?(.x, SIMD3(10, 1, 10))
        viewport.gizmo.finished?()
        viewport.gizmo.cancelled?()
        viewport.selectionHandles.resized?(.zero, .init(x: 15, y: 1, z: 15))
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection, selected)
        XCTAssertNil(editing.preview)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testExplicitToolSearchAndFlightTransitionsKeepExactlyOneMode() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        for (tool, mode) in [(PointerTool.select, WorkspaceEditorMode.select), (.paint, .paint), (.erase, .erase), (.terrain, .terrain)] {
            session.choosePointerTool(tool)
            XCTAssertEqual(session.editorMode, mode)
            XCTAssertEqual(PointerTool.allCases.filter { session.selectedPointerTool == $0 }, [tool])
            session.chooseSceneLook(true)
            XCTAssertEqual(session.editorMode, mode)
            XCTAssertEqual(session.selectedPointerTool, tool)
            session.chooseSceneLook(false)
            session.openSearch()
            XCTAssertEqual(session.editorMode, .search)
            XCTAssertEqual(session.selectedPointerTool, .select)
            XCTAssertTrue(session.canPickScene)
            XCTAssertFalse(session.canBrushScene)
        }
        session.choosePointerTool(.paint)
        session.choosePaletteTab(.entities)
        session.choosePalette("minecraft:boat", kind: .entity)
        session.choosePointerTool(.erase)
        await session.palettePlacement.wait()
        XCTAssertEqual(session.editorMode, .erase)
        XCTAssertEqual(editing.brushModel.pointerTool, .erase)
        XCTAssertFalse(editing.isStamping)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testIsolateToolTransitionsKeepTheDocumentRoleAndReturnState() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        source.select(BlockSelection(.zero, .init(x: 2, y: 0, z: 2)))
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let session = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        XCTAssertEqual(editing.documentBounds, BlockSelection(.zero, .init(x: 7, y: 7, z: 7)))
        XCTAssertEqual(editing.selection, BlockSelection(.zero, .init(x: 2, y: 0, z: 2)))
        let selected = editing.selection
        let revision = await editing.document.revision
        for (tool, mode) in [
            (PointerTool.select, WorkspaceEditorMode.select), (.paint, .paint), (.terrain, .terrain), (.erase, .erase),
        ] {
            session.choosePointerTool(tool)
            XCTAssertEqual(session.editorMode, mode)
            XCTAssertEqual(session.selectedPointerTool, tool)
            XCTAssertTrue(session.isIsolatedWorkspace)
            XCTAssertEqual(session.commandContext, .document)
            XCTAssertEqual(session.canPickScene, tool == .select)
            XCTAssertEqual(session.canBrushScene, tool != .select)
            XCTAssertEqual(editing.usesTerrainBrush, tool == .terrain)
            XCTAssertEqual(editing.selection, selected)
            let input = session.sceneInputRevision
            session.choosePointerTool(tool)
            XCTAssertEqual(session.sceneInputRevision, input)
            root.workshop.returnToDocument()
            XCTAssertTrue(root.workshop.activeEditor == nil)
            root.workshop.resume(session)
            XCTAssertTrue(root.workshop.activeEditor === session)
            XCTAssertEqual(session.editorMode, mode)
            XCTAssertEqual(editing.selection, selected)
        }
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        await root.shutdown()
    }

    func testIsolatedLateMouseUpCannotSelectAfterSwitchingAwayAndBack() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try XCTUnwrap(root.editing)
        original.select(BlockSelection(.zero, .init(x: 2, y: 0, z: 2)))
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let session = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        let selected = editing.selection
        let window = ModeTestWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 650), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let viewport = MetalViewport(session: session)
        window.contentView = viewport
        viewport.frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
        window.makeFirstResponder(viewport)
        session.camera.position = SIMD3(0.5, 8, 0.5)
        session.camera.yaw = 0
        session.camera.pitch = 90
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: 520, y: 325), modifierFlags: [], timestamp: 1,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        }
        viewport.mouseDown(with: try mouse(.leftMouseDown))
        session.chooseIsolateTool(.paint)
        session.chooseIsolateTool(.select)
        viewport.updateInput()
        XCTAssertTrue(session.input.canSelect)
        viewport.mouseUp(with: try mouse(.leftMouseUp))
        await editing.waitForSelection()
        XCTAssertEqual(editing.selection, selected)
        XCTAssertEqual(session.editorMode, .select)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        window.contentView = nil
        window.close()
        await root.shutdown()
    }

    private func viewport(in session: DocumentSession) -> (NSWindow, MetalViewport) {
        let window = ModeTestWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 650), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let viewport = MetalViewport(session: session)
        window.contentView = viewport
        viewport.frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
        window.makeFirstResponder(viewport)
        session.startSelecting()
        viewport.updateInput()
        return (window, viewport)
    }

    private func mouse(_ type: NSEvent.EventType, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: 520, y: 325), modifierFlags: [], timestamp: 1,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
    }
}

@MainActor private final class ModeTestWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
