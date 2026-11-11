import AppKit
import Document
import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ReplaceSelectionTests: XCTestCase {
    func testReplacementConditionsAndMixturesDoNotLeakIntoPaintAndBothToolsKeepTheirSettings() async throws {
        try await independentPaintAndReplacement()
    }

    private func independentPaintAndReplacement() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 8, y: 0, z: 4)
        let region = BlockSelection(point, point + SIMD3(1, 1, 0))
        let source = try Data(contentsOf: fixture.file)
        let replacement = editing.materialModel.replacement
        replacement.filterExpression = "y=0..0"
        replacement.mixture = "1*gold_block;1*diamond_block"
        replacement.mixtureSeed = 37
        replacement.gradient = "X"
        replacement.blockIdentifier = "minecraft:dirt"
        editing.materialModel.mixture = "1*stone;1*dirt"
        editing.chooseMaterial("minecraft:glass")
        XCTAssertEqual(editing.materialModel.mixture, "")
        XCTAssertEqual(editing.materialModel.filterExpression, "")
        XCTAssertEqual(replacement.mixture, "1*gold_block;1*diamond_block")
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = false
        editing.setApplyImmediately(true)
        let ray = BlockRay(origin: SIMD3(8.5, 10, 4.5), direction: SIMD3(0, -1, 0))
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        await editing.waitForAction()
        let painted = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(painted.state(.zero)?.name, "minecraft:glass", editing.statusModel.message)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(undone.state(.zero)?.name, "minecraft:stone")
        editing.choosePointerTool(.select)
        editing.select(region)
        editing.materialModel.replaceAll = true
        editing.proposeReplacement()
        await editing.waitForAction()
        let replaced = try await editing.document.readSelection(region)
        XCTAssertTrue(["minecraft:gold_block", "minecraft:diamond_block"].contains(replaced.state(.zero)?.name ?? ""))
        XCTAssertEqual(replaced.state(BlockPosition(x: 0, y: 1, z: 0)), .air)
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:glass")
        XCTAssertEqual(replacement.filterExpression, "y=0..0")
        XCTAssertEqual(replacement.mixtureSeed, 37)
        XCTAssertEqual(replacement.gradient, "X")
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await fixture.session.shutdown()
    }

    func testAllAndAirUseTheSharedPreviewImmediateAndSingleUndoWithoutWritingTheSource() async throws {
        for immediate in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let area = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 5, y: 1, z: 5))
            let bytes = try Data(contentsOf: fixture.file)
            editing.select(area)
            let before = try await editing.document.readSelection(SelectionRequest(selection: area))
            editing.materialModel.replaceAll = true
            editing.materialModel.replaceIdentifier = "invalid[source"
            editing.materialModel.replacement.blockIdentifier = "minecraft:gold_block"
            editing.setApplyImmediately(immediate)
            editing.proposeReplacement()
            if !immediate {
                let unchanged = try await editing.document.readSelection(SelectionRequest(selection: area))
                XCTAssertEqual(unchanged.value.indices, before.value.indices)
                XCTAssertNotNil(editing.preview)
                editing.setApplyImmediately(true)
                XCTAssertFalse(editing.brushModel.applyImmediately)
                let history = await editing.document.history()
                XCTAssertTrue(history.entries.isEmpty)
                editing.apply()
            }
            await editing.waitForAction()
            let replaced = try await editing.document.readSelection(SelectionRequest(selection: area))
            XCTAssertTrue(replaced.value.indices.allSatisfy { replaced.value.palette[Int($0)].name == "minecraft:gold_block" })
            XCTAssertTrue(replaced.value.objects.isEmpty)
            let accepted = await editing.document.history()
            XCTAssertEqual(accepted.entries.count, 1)
            editing.undo()
            await editing.waitForAction()
            let restored = try await editing.document.readSelection(SelectionRequest(selection: area))
            XCTAssertEqual(restored.value.indices, before.value.indices)
            XCTAssertEqual(restored.value.objects, before.value.objects)
            XCTAssertEqual(restored.value.entities, before.value.entities)
            editing.redo()
            await editing.waitForAction()
            editing.materialModel.replacement.blockIdentifier = "minecraft:air"
            editing.setApplyImmediately(true)
            editing.proposeReplacement()
            await editing.waitForAction()
            let cleared = try await editing.document.readSelection(SelectionRequest(selection: area))
            XCTAssertTrue(cleared.value.indices.allSatisfy { cleared.value.palette[Int($0)].isAir })
            XCTAssertEqual(cleared.value.entities, before.value.entities)
            editing.undo()
            await editing.waitForAction()
            let gold = try await editing.document.readSelection(SelectionRequest(selection: area))
            XCTAssertTrue(gold.value.indices.allSatisfy { gold.value.palette[Int($0)].name == "minecraft:gold_block" })
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            await session.shutdown()
        }
    }

    func testConcreteSourceReplacesOnlyMatchingBlocksAndInvalidTargetIsAtomic() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let area = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 5, y: 1, z: 5))
        editing.select(area)
        let before = try await editing.document.readSelection(SelectionRequest(selection: area))
        editing.materialModel.replaceAll = false
        editing.materialModel.replaceIdentifier = "minecraft:stone"
        editing.materialModel.replacement.blockIdentifier = "minecraft:gold_block"
        editing.setApplyImmediately(true)
        editing.proposeReplacement()
        await editing.waitForAction()
        let after = try await editing.document.readSelection(SelectionRequest(selection: area))
        for y in 0..<2 {
            for z in 0..<5 {
                for x in 0..<5 {
                    let point = BlockPosition(x: x, y: y, z: z)
                    let old = before.value.state(point)
                    XCTAssertEqual(after.value.state(point)?.name, old?.name == "minecraft:stone" ? "minecraft:gold_block" : old?.name)
                }
            }
        }
        XCTAssertEqual(after.value.objects, before.value.objects)
        editing.materialModel.replacement.blockIdentifier = "minecraft:stone[not_a_property=true]"
        editing.proposeReplacement()
        await editing.waitForAction()
        let unchanged = try await editing.document.readSelection(SelectionRequest(selection: area))
        XCTAssertEqual(unchanged.value.indices, after.value.indices)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testReplacementKeepsViewportSelectionTabAndFormFocusInTheSameSelectRoute() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(.init(.zero, .zero))
        let window = ReplacementTestWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1040, height: 650), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let viewport = MetalViewport(session: session)
        window.contentView = viewport
        viewport.frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
        window.makeFirstResponder(viewport)
        defer {
            window.contentView = nil
            window.close()
        }
        session.startSelecting()
        viewport.updateInput()
        session.openReplacement()
        XCTAssertTrue(session.replacementShown)
        XCTAssertEqual(session.editorMode, .select)
        XCTAssertTrue(session.acceptsSceneInput)
        XCTAssertTrue(session.canPickScene)
        session.camera.position = SIMD3(1.5, 5, 2.5)
        session.camera.yaw = 0
        session.camera.pitch = 90
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: 520, y: 325), modifierFlags: [], timestamp: 1,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
            if type == .leftMouseDown { viewport.mouseDown(with: event) } else { viewport.mouseUp(with: event) }
        }
        await editing.waitForSelection()
        XCTAssertEqual(editing.selection, .init(.init(x: 1, y: 0, z: 2), .init(x: 1, y: 0, z: 2)))
        let tab = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 2,
                windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: ViewportKey.tab
            ))
        XCTAssertFalse(viewport.handleWorkspaceKey(with: tab, editingText: true))
        XCTAssertTrue(session.cursorMode)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: tab))
        XCTAssertFalse(session.cursorMode)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: tab))
        XCTAssertTrue(session.cursorMode)
        XCTAssertEqual(session.editorMode, .select)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }
}

@MainActor private final class ReplacementTestWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
