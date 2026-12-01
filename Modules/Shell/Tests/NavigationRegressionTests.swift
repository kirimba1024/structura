import AppKit
import Assets
import Formats
import Maps
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class NavigationRegressionTests: XCTestCase {
    @MainActor func testVisibleEditAndFlyUseTheSameSafeTransitionsAsTab() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        var focused = 0
        session.focusScene = { focused += 1 }
        session.chooseSceneLook(true)
        session.camera.keys.insert(ViewportKey.w)
        session.camera.inputAt = 1
        session.input.rightButtonHeld = true
        session.chooseSceneLook(false)
        XCTAssertFalse(session.input.prefersLook)
        XCTAssertFalse(session.input.rightButtonHeld)
        XCTAssertTrue(session.camera.keys.isEmpty)
        XCTAssertNil(session.camera.inputAt)
        editing.choosePointerTool(.paint)
        editing.beginStroke(fixture.ray(1.5))
        XCTAssertTrue(editing.brushModel.strokeActive)
        session.camera.keys.insert(ViewportKey.w)
        session.camera.inputAt = 2
        session.chooseSceneLook(true)
        XCTAssertTrue(session.input.prefersLook)
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertTrue(session.camera.keys.isEmpty)
        XCTAssertNil(session.camera.inputAt)
        await editing.waitForStroke()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(focused, 3)
        session.toggleLook()
        XCTAssertFalse(session.input.prefersLook)
        session.choosePointerTool(.terrain)
        editing.brushModel.terrainOperation = .lower
        XCTAssertTrue(session.showsToolControls)
        let viewport = MetalViewport(session: session)
        let tab = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: "\t",
                charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: ViewportKey.tab))
        XCTAssertTrue(viewport.handleWorkspaceKey(with: tab))
        XCTAssertTrue(session.isFlying)
        XCTAssertFalse(session.showsToolControls)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: tab))
        XCTAssertTrue(session.showsToolControls)
        XCTAssertEqual(editing.brushModel.terrainOperation, .lower)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: tab))
        session.choosePointerTool(.select)
        XCTAssertFalse(session.isFlying)
        XCTAssertFalse(session.showsToolControls)
        session.sheet = .issues
        session.chooseSceneLook(true)
        XCTAssertFalse(session.input.prefersLook)
        await session.shutdown()
    }

    @MainActor func testEscapeCancelsPreviewAndSelectionWhileTabStaysWithForms() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let viewport = MetalViewport(session: session)
        session.exit.terminate = {}
        session.input.prefersLook = false
        editing.select(BlockSelection(.zero, .init(x: 8, y: 0, z: 7)))
        editing.blockTransform.rotate(around: .y, quarters: 1, from: .identity, in: editing)
        await editing.blockTransform.waitUntilIdle()
        XCTAssertNotNil(editing.preview)
        func event(_ key: UInt16, _ time: Double, repeated: Bool = false) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil, characters: "",
                    charactersIgnoringModifiers: "", isARepeat: repeated, keyCode: key))
        }
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try event(ViewportKey.escape, 1)))
        XCTAssertNil(editing.preview)
        XCTAssertTrue(session.hasSelection)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try event(ViewportKey.escape, 1.1)))
        XCTAssertFalse(session.hasSelection)
        XCTAssertNil(session.sheet)
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try event(ViewportKey.tab, 1.2), editingText: true))
        XCTAssertFalse(session.input.prefersLook)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try event(ViewportKey.tab, 1.3)))
        XCTAssertTrue(session.input.prefersLook)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try event(ViewportKey.tab, 1.4, repeated: true)))
        XCTAssertTrue(session.input.prefersLook)
        viewport.keyDown(with: try event(ViewportKey.escape, 1.5))
        XCTAssertEqual(session.sheet, .exit)
        viewport.keyDown(with: try event(ViewportKey.escape, 1.6))
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertFalse(session.exit.closed)
        XCTAssertFalse(session.closing)
        await session.shutdown()
    }
    func testFreeLookSurvivesTemporaryPointerAndFocusLoss() {
        var input = ViewportInput()
        XCTAssertTrue(input.prefersLook)
        XCTAssertFalse(input.looking)
        input.active = true
        XCTAssertTrue(input.looking)
        input.rightButtonHeld = true
        input.rightButtonHeld = false
        XCTAssertTrue(input.looking)
        input.optionHeld = true
        XCTAssertFalse(input.looking)
        input.optionHeld = false
        XCTAssertTrue(input.looking)
        input.suspend()
        XCTAssertTrue(input.prefersLook)
        XCTAssertFalse(input.looking)
        input.active = true
        XCTAssertTrue(input.looking)
        input.prefersLook = false
        input.rightButtonHeld = true
        XCTAssertTrue(input.looking)
        input.rightButtonHeld = false
        XCTAssertFalse(input.looking)
    }

    func testShiftOnlyExtendsInCursorAndOptionTemporarilyEnablesSelection() {
        var input = ViewportInput()
        input.active = true
        input.shiftHeld = true
        XCTAssertFalse(input.canSelect)
        XCTAssertFalse(input.extending)
        input.optionHeld = true
        XCTAssertFalse(input.looking)
        XCTAssertTrue(input.canSelect)
        XCTAssertTrue(input.extending)
        input.optionHeld = false
        XCTAssertFalse(input.canSelect)
        XCTAssertFalse(input.extending)
        input.prefersLook = false
        XCTAssertTrue(input.canSelect)
        XCTAssertTrue(input.extending)
        input.rightButtonHeld = true
        XCTAssertFalse(input.cursorMode)
        XCTAssertFalse(input.extending)
        input.rightButtonHeld = false
        input.suspend()
        XCTAssertTrue(input.cursorMode)
        XCTAssertFalse(input.canSelect)
    }

    @MainActor func testFlightCornerKeysKeepSelectionAndExplicitPickUsesCursor() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("draft").path]))
        session.open(
            world,
            preparedMaterials: MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0]))
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let viewport = MetalViewport(session: session)
        editing.choose(BlockPosition(x: 1, y: 1, z: 1), extending: false)
        let selected = editing.selection
        session.camera.position = SIMD3(30, 75, 40)
        session.input.active = true
        session.input.shiftHeld = true
        func press(_ code: UInt16) throws {
            viewport.keyDown(
                with: try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 1, windowNumber: 0, context: nil, characters: "1",
                        charactersIgnoringModifiers: "1", isARepeat: false, keyCode: code)))
        }
        for code: UInt16 in [18, 19, 36] { try press(code) }
        XCTAssertEqual(editing.selection, selected)
        editing.selectionModel.pickingCorner = true
        session.startSelecting()
        XCTAssertTrue(session.input.canSelect)
        XCTAssertEqual(editing.selectionModel.pickingCorner, true)
        try press(19)
        XCTAssertEqual(editing.cornerB, BlockPosition(x: 30, y: 75, z: 40))
        session.startLooking()
        XCTAssertNil(editing.selectionModel.pickingCorner)
        XCTAssertFalse(session.input.extending)
        await session.shutdown()
    }

    @MainActor func testRepeatedViewportEscapeOffersExitAfterCancellingWithoutClosingTheDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.editing?.clear()
        session.exit.terminate = { XCTFail("Escape must only offer exit") }
        let viewport = MetalViewport(session: session)
        session.input.prefersLook = false
        func escape(_ time: TimeInterval, repeat repeated: Bool = false) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil, characters: "\u{1b}",
                    charactersIgnoringModifiers: "\u{1b}", isARepeat: repeated, keyCode: 53))
        }
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try escape(99), editingText: true))
        XCTAssertNil(session.sheet)
        viewport.keyDown(with: try escape(100))
        XCTAssertTrue(session.input.prefersLook)
        XCTAssertNil(session.sheet)
        viewport.keyDown(with: try escape(100.1, repeat: true))
        XCTAssertNil(session.sheet)
        viewport.keyDown(with: try escape(100.2))
        XCTAssertEqual(session.sheet, .exit)
        for time in [101.0, 102.0, 103.0] {
            viewport.keyDown(with: try escape(time))
            XCTAssertEqual(session.sheet, .exit)
        }
        XCTAssertFalse(session.exit.closed)
        XCTAssertFalse(session.closing)
        session.exit.continueEditing()
        XCTAssertNil(session.sheet)
        viewport.keyDown(with: try escape(104))
        XCTAssertEqual(session.sheet, .exit)
        await session.shutdown()
    }

    @MainActor func testOpeningImmediatelyShowsAStageAndCanBeCancelled() throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        session.open(URL(fileURLWithPath: "/private/tmp/structura-opening-feedback-test"))
        XCTAssertEqual(session.openingStage, "Reading world…")
        XCTAssertEqual(session.openingName, "structura-opening-feedback-test")
        session.cancelOpening()
        XCTAssertNil(session.openingStage)
        XCTAssertNil(session.editing)
        XCTAssertEqual(session.status, "Opening cancelled")
    }

    @MainActor func testWorkspaceKeysShareOverlayRepeatAndTextEditingRules() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("drafts").path]))
        session.open(
            world,
            preparedMaterials: MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0]))
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.perform { document, id in try await document.fill(BlockSelection(point, point), with: .air, id: id) }
        await editing.waitForAction()
        XCTAssertTrue(session.exit.hasUnsavedChanges)
        var terminations = 0
        session.exit.terminate = { terminations += 1 }
        let viewport = MetalViewport(session: session)
        func event(_ key: UInt16, at time: TimeInterval = 10, repeated: Bool = false) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil, characters: "",
                    charactersIgnoringModifiers: "", isARepeat: repeated, keyCode: key))
        }
        session.showWorkspace(.tools(.blocks))
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try event(ViewportKey.escape)))
        XCTAssertNil(session.toolWorkspace)
        session.showWorkspace(.data(DataEditorContext(target: .block, title: "Block")))
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try event(ViewportKey.map), editingText: true))
        XCTAssertFalse(session.maps.shown)
        XCTAssertNotNil(session.dataEditor)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try event(ViewportKey.map)))
        XCTAssertTrue(session.maps.shown)
        XCTAssertNil(session.dataEditor)
        viewport.keyDown(with: try event(ViewportKey.map, repeated: true))
        XCTAssertTrue(session.maps.shown)
        viewport.keyDown(with: try event(ViewportKey.escape))
        XCTAssertFalse(session.maps.shown)
        session.showWorkspace(.data(DataEditorContext(target: .block, title: "Block")))
        viewport.keyDown(with: try event(ViewportKey.escape, at: 10.1))
        XCTAssertNil(session.dataEditor)
        XCTAssertNil(session.sheet)
        session.startSelecting()
        viewport.keyDown(with: try event(ViewportKey.escape, at: 10.2))
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try event(ViewportKey.escape, at: 10.3, repeated: true)))
        XCTAssertNil(session.sheet)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try event(ViewportKey.escape, at: 10.4)))
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try event(ViewportKey.escape, at: 10.5)))
        XCTAssertFalse(session.exit.closed)
        XCTAssertEqual(terminations, 0)
        XCTAssertTrue(session.exit.hasUnsavedChanges)
        XCTAssertTrue(session.editing === editing)
        session.exit.request()
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try event(ViewportKey.escape, at: 10.6)))
        XCTAssertEqual(session.sheet, .exit)
        await session.shutdown()
    }

    func testMapZoomRejectsInvalidGesturesAndSupportsWorldScale() {
        for scale in [0, -1, Double.nan, Double.infinity, -Double.infinity] {
            XCTAssertNil(MapInteraction.radius(8, magnification: scale))
        }
        XCTAssertNil(MapInteraction.radius(8, magnification: .leastNonzeroMagnitude))
        XCTAssertEqual(MapInteraction.radius(8, magnification: .greatestFiniteMagnitude), -0.375)
        XCTAssertEqual(MapInteraction.radius(8, magnification: 2), 3.75)
        XCTAssertEqual(MapInteraction.radius(8, magnification: 0.5), 16.5)
        XCTAssertFalse(MapInteraction.contains(CGPoint(x: CGFloat.infinity, y: 1), size: CGSize(width: 100, height: 100)))
        XCTAssertFalse(MapInteraction.contains(CGPoint(x: 1, y: 1), size: .zero))
        XCTAssertFalse(MapInteraction.contains(CGPoint(x: 101, y: 1), size: CGSize(width: 100, height: 100)))
    }
}
