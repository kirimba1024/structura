import AppKit
import DataUI
import Document
import Editing
import Meshing
import PixelUI
import Rendering
import SwiftUI
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class NativeEditorHistoryTests: XCTestCase {
    func testNativeIntegerInputKeepsEveryDigitOfSignedSeedsAndRejectsFractionsAndOverflow() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let input = HeadlessHistoryInput(session: fixture.session)
        defer { input.close() }
        var value = 0
        let panel = NSHostingView(
            rootView: PixelIntegerField(
                "Generation seed", value: Binding(get: { value }, set: { value = $0 }), range: Int.min...Int.max,
                detail: "Repeat the exact signed seed."
            )
            .hoverHints())
        panel.frame = .init(x: 20, y: 20, width: 304, height: 28)
        input.root.addSubview(panel)
        await input.settle()
        let field = try XCTUnwrap(input.descendants(panel).compactMap { $0 as? NSTextField }.first { $0.isEditable })
        for (text, expected) in [
            ("9007199254740993", 9_007_199_254_740_993), (String(Int.max), Int.max), (String(Int.min), Int.min),
            (String(Int.min + 1), Int.min + 1), ("9223372036854775808", Int.min + 1), ("1.5", Int.min + 1), ("42", 42),
        ] {
            XCTAssertTrue(input.window.makeFirstResponder(field))
            await input.settle()
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            try input.key(text, code: 0)
            try input.key("\r", code: ViewportKey.enter)
            await input.settle()
            XCTAssertEqual(value, expected, text)
        }
        XCTAssertFalse(input.window.isVisible)
        await fixture.session.shutdown()
    }

    func testNativeDecimalCoordinateInputChecksBoundsAndKeepsItsFullPrecision() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let input = HeadlessHistoryInput(session: fixture.session)
        defer { input.close() }
        var values = [1.25, 1.25, 0.125]
        let panel = NSHostingView(
            rootView: VStack(spacing: Appearance.grid) {
                PixelDecimalField("Closed range", value: Binding(get: { values[0] }, set: { values[0] = $0 }), range: -2...3, detail: "Closed boundary.")
                PixelDecimalField("Open upper bound", value: Binding(get: { values[1] }, set: { values[1] = $0 }), range: -2..<3, detail: "Open boundary.")
                PixelDecimalField(
                    "Height", value: Binding(get: { values[2] }, set: { values[2] = $0 }), range: -2048..<2048, axis: 1, detail: "Height in blocks.")
            }.hoverHints())
        panel.frame = .init(x: 20, y: 20, width: 304, height: 120)
        input.root.addSubview(panel)
        await input.settle()
        let hints = input.descendants(panel).compactMap { $0 as? HoverHintTarget }
        let fields = try ["Closed range\n", "Open upper bound\n", "Height · Y\n"].map { prefix in
            let hint = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(prefix) == true })
            let rect = hint.convert(hint.bounds, to: panel)
            return try XCTUnwrap(
                input.descendants(panel).compactMap { $0 as? NSTextField }.first {
                    let bounds = $0.convert($0.bounds, to: panel)
                    return $0.isEditable && rect.contains(CGPoint(x: bounds.midX, y: bounds.midY))
                })
        }
        for (index, text, expected) in [
            (0, "3", 3.0), (1, "3", 1.25), (2, "-2048", -2048.0), (2, "2048", -2048.0),
            (2, "2047.9999999999998", Double(2048).nextDown), (2, "-0.125", -0.125), (2, "0.1234567890123456", 0.1234567890123456),
        ] {
            XCTAssertTrue(input.window.makeFirstResponder(fields[index]))
            await input.settle()
            let editor = try XCTUnwrap(fields[index].currentEditor() as? NSTextView)
            editor.selectAll(nil)
            try input.key(text, code: 0)
            try input.key("\r", code: ViewportKey.enter)
            await input.settle()
            XCTAssertEqual(values[index], expected, text)
        }
        XCTAssertTrue(input.window.makeFirstResponder(fields[2]))
        await input.settle()
        try input.key("\r", code: ViewportKey.enter)
        await input.settle()
        XCTAssertEqual(values[2], 0.1234567890123456)
        XCTAssertFalse(input.window.isVisible)
        await fixture.session.shutdown()
    }

    func testNativeUndoAndRedoKeepOneUnfinishedTextGroupAndDoNotCancelTheScenePreview() async throws {
        for redo in [false, true] { try await verifyNativeTextHistory(redo: redo, menu: false) }
    }

    func testNativeMenuUndoAndRedoSynchronizeTheFieldAndRejectItsPreviousFocus() async throws {
        for redo in [false, true] { try await verifyNativeTextHistory(redo: redo, menu: true) }
    }

    func testNativeUndoDoesNotRepeatAnExistingTextChangeNotification() throws {
        try verifyNativeUndoNotification(from: "changed", to: "original", notifying: true)
    }

    func testNativeUndoNotifiesForCanonicallyEquivalentTextWithDifferentBytes() throws {
        try verifyNativeUndoNotification(from: "caf\u{00e9}", to: "cafe\u{0301}", notifying: false)
    }

    private func verifyNativeUndoNotification(from before: String, to after: String, notifying: Bool) throws {
        _ = NSApplication.shared
        let window = HeadlessHistoryWindow(contentRect: .init(x: 0, y: 0, width: 300, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            XCTAssertFalse(window.isVisible)
            window.contentView = nil
            window.close()
        }
        let text = NSTextView(frame: .init(x: 0, y: 0, width: 300, height: 100))
        text.allowsUndo = true
        text.string = before
        window.contentView = text
        XCTAssertTrue(window.makeFirstResponder(text))
        let manager = try XCTUnwrap(text.undoManager)
        manager.registerUndo(withTarget: text) { target in
            MainActor.assumeIsolated {
                target.string = after
                if notifying { target.didChangeText() }
            }
        }
        let change = expectation(forNotification: NSText.didChangeNotification, object: text)
        change.assertForOverFulfill = true
        XCTAssertTrue(NativeTextUndo.undo.perform(in: text))
        XCTAssertEqual(Array(text.string.utf8), Array(after.utf8))
        XCTAssertEqual(XCTWaiter.wait(for: [change], timeout: 1), .completed)
        XCTAssertFalse(NativeTextUndo.undo.perform(in: text))
    }

    private func verifyNativeTextHistory(redo restoresTypedValue: Bool, menu usesMenu: Bool) async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let input = HeadlessHistoryInput(session: session)
        defer { input.close() }
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        editing.blockTransform.move(.init(x: 8, y: 1, z: 5), in: editing)
        await editing.blockTransform.waitUntilIdle()
        await input.settle()
        let preview = editing.previewHistoryState
        XCTAssertNotNil(editing.preview)
        let text = NSHostingView(
            rootView: TextField("Material", text: Binding(get: { editing.materialModel.blockIdentifier }, set: { editing.materialModel.blockIdentifier = $0 })))
        text.frame = .init(x: 20, y: 20, width: 280, height: 40)
        input.root.addSubview(text)
        await input.settle()
        let field = try XCTUnwrap(input.descendants(text).compactMap { $0 as? NSTextField }.first)
        let original = editing.materialModel.blockIdentifier
        let cursor = editing.editHistory.cursor
        XCTAssertTrue(input.window.makeFirstResponder(field))
        await input.settle()
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        try input.key("a", code: ViewportKey.a)
        await input.settle()
        XCTAssertEqual(editing.materialModel.blockIdentifier, "a")
        XCTAssertEqual(editing.editHistory.cursor, cursor)
        let undo = try XCTUnwrap(editor.undoManager)
        XCTAssertTrue(undo.canUndo)
        let historyInput = try XCTUnwrap(input.descendants(input.historyHost).compactMap { $0 as? EditorHistoryInput.InputView }.first)
        let coordinator = EditorHistoryInput.Coordinator()
        let controller = ApplicationMenu(session: session, includesSections: false)
        for redo in restoresTypedValue ? [false, true] : [false] {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: redo ? [.command, .shift] : .command, timestamp: 1,
                    windowNumber: input.window.windowNumber, context: nil, characters: redo ? "Я" : "я", charactersIgnoringModifiers: "я",
                    isARepeat: false, keyCode: ViewportKey.z))
            XCTAssertFalse(input.viewport.handleWorkspaceKey(with: event, editingText: true))
            if usesMenu {
                let menu = NSMenu(title: "Edit")
                controller.edit(menu, textEditor: editor)
                let verb = redo ? "Redo" : "Undo"
                let name = redo ? undo.redoActionName : undo.undoActionName
                let title = name.isEmpty ? verb : "\(verb) \(name)"
                let item = try XCTUnwrap(menu.item(withTitle: title) as? CommandMenuItem)
                XCTAssertTrue(item.validateMenuItem(item))
                XCTAssertTrue(item.toolTip?.contains(title) == true)
                XCTAssertEqual(item.keyEquivalent, redo ? "Z" : "z")
                XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
            } else {
                XCTAssertTrue(coordinator.receive(event, in: historyInput))
            }
            await input.settle()
            let expected = redo ? "a" : original
            XCTAssertEqual(editor.string, expected)
            XCTAssertEqual(editing.materialModel.blockIdentifier, expected)
            XCTAssertEqual(editing.editHistory.cursor, cursor)
            XCTAssertEqual(editing.previewHistoryState, preview)
            if !(redo ? undo.canRedo : undo.canUndo) {
                XCTAssertTrue(coordinator.receive(event, in: historyInput))
                XCTAssertEqual(editing.materialModel.blockIdentifier, expected)
                XCTAssertEqual(editing.editHistory.cursor, cursor)
                XCTAssertEqual(editing.previewHistoryState, preview)
            }
        }
        let stale = try XCTUnwrap((restoresTypedValue ? NativeTextUndo.undo : .redo).menuItem(in: editor) as? CommandMenuItem)
        XCTAssertTrue(stale.validateMenuItem(stale))
        let commit = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 2,
                windowNumber: input.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: false, keyCode: ViewportKey.enter))
        coordinator.receive(commit, in: historyInput)
        try input.key("\r", code: ViewportKey.enter)
        let expected = restoresTypedValue ? "a" : original
        let committedCursor = cursor
        await input.settle(until: { editing.editHistory.cursor == committedCursor })
        XCTAssertEqual(editing.materialModel.blockIdentifier, expected)
        XCTAssertEqual(editing.editHistory.cursor, committedCursor)
        XCTAssertTrue(input.window.makeFirstResponder(input.viewport))
        await input.settle()
        XCTAssertFalse(stale.validateMenuItem(stale))
        XCTAssertEqual(stale.toolTip, "Focus this text field again")
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(stale.action), to: stale.target, from: stale))
        await input.settle()
        XCTAssertEqual(editing.materialModel.blockIdentifier, expected)
        XCTAssertEqual(editing.editHistory.cursor, committedCursor)
        XCTAssertEqual(editing.previewHistoryState, preview)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertFalse(input.window.isVisible)
        await session.shutdown()
    }

    func testNativeTildeAndReturnDoNotFlyOrApplyTheScenePreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let input = HeadlessHistoryInput(session: session)
        defer { input.close() }
        await input.settle()
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        editing.blockTransform.move(.init(x: 8, y: 1, z: 5), in: editing)
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        let preview = editing.previewHistoryState
        let original = await editing.document.snapshot().stateDigest
        let text = NSTextView(frame: .init(x: 20, y: 20, width: 200, height: 80))
        text.isRichText = false
        input.root.addSubview(text)
        XCTAssertTrue(input.window.makeFirstResponder(text))
        try input.key("~", code: ViewportKey.console, modifiers: .shift)
        try input.key("\r", code: ViewportKey.enter)
        XCTAssertEqual(text.string, "~\n")
        XCTAssertTrue(input.window.firstResponder === text)
        XCTAssertFalse(session.input.prefersLook)
        XCTAssertEqual(editing.previewHistoryState, preview)
        let unchanged = await editing.document.snapshot().stateDigest
        XCTAssertEqual(unchanged, original)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertFalse(input.window.isVisible)
        await session.shutdown()
    }

    func testNativeSelectionAndPreviewStayOutsideTheSingleAcceptedDataAction() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let input = HeadlessHistoryInput(session: session)
        defer { input.close() }
        await input.settle()
        try input.verifyMounted()
        let source = try Data(contentsOf: fixture.file)
        let original = await editing.document.snapshot().stateDigest
        let start = editing.editHistory.cursor
        session.camera.position = SIMD3(1, 0, 1)
        try input.key("1", code: ViewportKey.cornerA)
        await input.settle()
        XCTAssertEqual(editing.cornerA, .init(x: 1, y: 0, z: 1))
        XCTAssertEqual(editing.editHistory.cursor, start)
        try input.key("1", code: ViewportKey.cornerA)
        await input.settle()
        XCTAssertEqual(editing.editHistory.cursor, start)
        session.camera.position = SIMD3(3, 1, 3)
        try input.key("2", code: ViewportKey.cornerB)
        await input.settle()
        XCTAssertEqual(editing.cornerB, .init(x: 3, y: 1, z: 3))
        XCTAssertEqual(editing.editHistory.cursor, start)
        input.frameSelection()
        let bounds = try XCTUnwrap(input.viewport.subviews.compactMap { $0 as? SelectionBoundsHandles }.first)
        let face = try XCTUnwrap(bounds.handles.first { $0.grip == .init(0, 1, 0) })
        let vector = try XCTUnwrap(face.vectors[1])
        let resizedPoint = CGPoint(x: face.point.x + vector.x * 2.4, y: face.point.y + vector.y * 2.4)
        try input.mouse(.leftMouseDown, at: face.point)
        try input.mouse(.leftMouseDragged, at: resizedPoint)
        try input.mouse(.leftMouseUp, at: resizedPoint)
        await input.settle()
        XCTAssertEqual(editing.cornerB, .init(x: 3, y: 3, z: 3))
        XCTAssertEqual(editing.editHistory.cursor, start)
        let resized = editing.selectionModel.snapshot
        input.frameSelection()
        let gizmo = try XCTUnwrap(input.viewport.subviews.compactMap { $0 as? PlacementGizmo }.first)
        let handle = try XCTUnwrap(gizmo.handles.first { $0.axis == 0 })
        let length = hypot(handle.end.x - handle.start.x, handle.end.y - handle.start.y)
        let movedPoint = CGPoint(
            x: handle.end.x + (handle.end.x - handle.start.x) / length * 60,
            y: handle.end.y + (handle.end.y - handle.start.y) / length * 60)
        try input.mouse(.leftMouseDown, at: handle.end)
        try input.mouse(.leftMouseDragged, at: movedPoint)
        await input.settle()
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(editing.editHistory.cursor, start)
        try input.keyEvent(.keyUp, text: "w", code: ViewportKey.w)
        let other = NSWindow(contentRect: .init(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        defer { other.close() }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: other)
        await input.settle()
        XCTAssertTrue(gizmo.isDragging)
        XCTAssertEqual(editing.editHistory.cursor, start)
        try input.mouse(.leftMouseUp, at: movedPoint)
        await input.settle()
        XCTAssertEqual(editing.editHistory.cursor, start)
        XCTAssertNotEqual(editing.preview?.placement?.origin, resized.selected.a)
        try input.key("r", code: ViewportKey.rotate)
        await input.settle()
        XCTAssertEqual(editing.editHistory.cursor, start)
        input.frameSelection()
        gizmo.selectAxis(.y)
        let mirror = try XCTUnwrap(gizmo.mirrorRect)
        try input.click(at: .init(x: mirror.midX, y: mirror.midY))
        await input.settle()
        XCTAssertEqual(editing.editHistory.cursor, start)
        XCTAssertTrue(editing.blockTransform.rotation.reflected)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        let unchanged = await editing.document.snapshot().stateDigest
        XCTAssertEqual(unchanged, original)
        XCTAssertFalse(editing.statusModel.isDirty)
        try input.key("\r", code: ViewportKey.enter)
        await input.settle()
        XCTAssertEqual(editing.editHistory.cursor, start + 1)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.isDirty)
        let accepted = await editing.document.snapshot().stateDigest
        XCTAssertNotEqual(accepted, original)
        try input.command("Undo", section: "Edit")
        await input.settle()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.selectionModel.snapshot, resized)
        XCTAssertFalse(editing.canApplyPreview)
        let undone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(undone, original)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(editing.editHistory.cursor, start)
        try input.command("Redo", section: "Edit")
        await input.settle()
        let redone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(redone, accepted)
        XCTAssertTrue(editing.statusModel.isDirty)
        try input.command("Undo", section: "Edit")
        await input.settle()
        XCTAssertTrue(editing.statusModel.canRedo)
        try input.command("Face shading", section: "View")
        await input.settle()
        XCTAssertTrue(editing.statusModel.canRedo)
        XCTAssertNil(editing.preview)
        let count = editing.editHistory.cursor
        session.camera.position += SIMD3(0.5, 0.5, 0)
        try input.mouse(.mouseMoved, at: .init(x: 10, y: 150))
        await input.settle()
        XCTAssertEqual(editing.editHistory.cursor, count)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testNativeControlTrackingAndTextCommitDoNotCreateDataHistory() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let input = HeadlessHistoryInput(session: fixture.session)
        defer { input.close() }
        let action = HistoryControlAction { editing.brushModel.brushHeight += 1 }
        defer { withExtendedLifetime(action) {} }
        let button = HistoryTrackingControl()
        button.target = action
        button.action = #selector(HistoryControlAction.invoke(_:))
        button.frame = .init(x: 20, y: 20, width: 180, height: 32)
        input.root.addSubview(button)
        await input.settle()
        let initial = editing.brushModel.brushHeight
        let start = editing.editHistory.cursor
        var releases = 0
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
            MainActor.assumeIsolated { if event.window === input.window { releases += 1 } }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        let point = CGPoint(x: button.frame.midX, y: button.frame.midY)
        try input.trackedClick(at: point)
        await input.settle()
        XCTAssertEqual(editing.brushModel.brushHeight, initial + 1)
        XCTAssertEqual(editing.editHistory.cursor, start)
        try input.trackedClick(at: point)
        try input.trackedClick(at: point)
        await input.settle()
        XCTAssertEqual(editing.brushModel.brushHeight, initial + 3)
        XCTAssertEqual(editing.editHistory.cursor, start)
        XCTAssertEqual(releases, 0)
        editing.undo()
        await input.settle()
        XCTAssertEqual(editing.brushModel.brushHeight, initial + 3)
        await fixture.session.shutdown()
    }

    func testReturnAndTabCommitNativeTextWithoutOtherWindowsSplittingItsHistory() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let input = HeadlessHistoryInput(session: fixture.session)
        defer { input.close() }
        let text = NSHostingView(
            rootView: TextField("Material", text: Binding(get: { editing.materialModel.blockIdentifier }, set: { editing.materialModel.blockIdentifier = $0 })))
        text.frame = .init(x: 20, y: 20, width: 280, height: 40)
        input.root.addSubview(text)
        await input.settle()
        let field = try XCTUnwrap(input.descendants(text).compactMap { $0 as? NSTextField }.first)
        let other = NSWindow(contentRect: .init(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        let foreignText = NSTextView(frame: .init(x: 0, y: 0, width: 100, height: 100))
        other.contentView = foreignText
        defer {
            other.contentView = nil
            other.close()
        }
        for (code, terminator) in [(ViewportKey.enter, "\r"), (ViewportKey.tab, "\t")] {
            let start = editing.editHistory.cursor
            XCTAssertTrue(input.window.makeFirstResponder(field))
            await input.settle()
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            try input.key("a", code: ViewportKey.a)
            await input.settle()
            XCTAssertEqual(editing.materialModel.blockIdentifier, "a")
            XCTAssertEqual(editing.editHistory.cursor, start)
            NotificationCenter.default.post(name: NSText.didEndEditingNotification, object: foreignText)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: other)
            await input.settle()
            XCTAssertEqual(editing.editHistory.cursor, start)
            try input.key("s", code: ViewportKey.s)
            try input.key(terminator, code: code)
            await input.settle()
            XCTAssertEqual(editing.materialModel.blockIdentifier, "as")
            XCTAssertEqual(editing.editHistory.cursor, start)
            input.window.makeFirstResponder(input.viewport)
            editing.undo()
            await input.settle()
            XCTAssertEqual(editing.materialModel.blockIdentifier, "as")
        }
        await fixture.session.shutdown()
    }

    func testEscapeBeforeReleaseRestoresTheSelectionAndCreatesNoExtraStep() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(.init(.init(x: 1, y: 0, z: 1), .init(x: 3, y: 1, z: 3)))
        let input = HeadlessHistoryInput(session: fixture.session)
        defer { input.close() }
        await input.settle()
        let gizmo = try XCTUnwrap(input.viewport.subviews.compactMap { $0 as? PlacementGizmo }.first)
        for existingPreview in [false, true] {
            if existingPreview {
                try input.key("r", code: ViewportKey.rotate)
                await input.settle()
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
            }
            input.frameSelection()
            let before = editing.selectionModel.snapshot
            let preview = editing.previewHistoryState
            let start = editing.editHistory.cursor
            let handle = try XCTUnwrap(gizmo.handles.first { $0.axis == 0 })
            let end = CGPoint(x: handle.end.x + 70, y: handle.end.y + 20)
            try input.mouse(.leftMouseDown, at: handle.end)
            try input.mouse(.leftMouseDragged, at: end)
            await input.settle()
            XCTAssertTrue(gizmo.isDragging)
            try input.key("\u{1b}", code: ViewportKey.escape)
            await input.settle()
            XCTAssertFalse(gizmo.isDragging)
            try input.mouse(.leftMouseUp, at: end)
            await input.settle()
            XCTAssertEqual(editing.selectionModel.snapshot, before)
            XCTAssertEqual(editing.previewHistoryState, preview)
            XCTAssertEqual(editing.canApplyPreview, existingPreview)
            XCTAssertEqual(editing.editHistory.cursor, start)
            XCTAssertFalse(editing.statusModel.isDirty)
        }
        await fixture.session.shutdown()
    }

    func testNativeCoordinateFieldCommitsOnReturnAndDiscardsTabAndEscape() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(.init(.init(x: 1, y: 0, z: 1), .init(x: 6, y: 1, z: 3)))
        let input = HeadlessHistoryInput(session: fixture.session)
        defer { input.close() }
        let panel = NSHostingView(rootView: SelectionBoundsPanel(editing: editing, compact: true).padding(8).hoverHints())
        panel.frame = .init(x: 20, y: 20, width: 320, height: 128)
        input.root.addSubview(panel)
        await input.settle()
        let hint = try XCTUnwrap(
            input.descendants(panel).compactMap { $0 as? HoverHintTarget }.first { $0.accessibilityHelp()?.hasPrefix("Corner A · X\n") == true })
        let rect = hint.convert(hint.bounds, to: panel)
        let field = try XCTUnwrap(
            input.descendants(panel).compactMap { $0 as? NSTextField }.first {
                let bounds = $0.convert($0.bounds, to: panel)
                return rect.contains(CGPoint(x: bounds.midX, y: bounds.midY))
            })
        for (text, code, terminator, terminalCode, expected) in [
            ("2", UInt16(19), "\r", ViewportKey.enter, 2), ("3", UInt16(20), "\t", ViewportKey.tab, 2),
            ("q", ViewportKey.q, "\u{1b}", ViewportKey.escape, 2),
        ] {
            let before = editing.selectionModel.snapshot
            let count = editing.editHistory.cursor
            XCTAssertTrue(input.window.makeFirstResponder(field))
            await input.settle()
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            try input.key(text, code: code)
            await input.settle()
            XCTAssertEqual(editing.selectionModel.snapshot, before)
            XCTAssertEqual(editing.editHistory.cursor, count)
            try input.key(terminator, code: terminalCode)
            await input.settle()
            XCTAssertEqual(editing.cornerA?.x, expected)
            XCTAssertEqual(editing.editHistory.cursor, count)
        }
        XCTAssertFalse(editing.statusModel.isDirty)
        await fixture.session.shutdown()
    }

    func testInventoryInlineQuantityFocusChangeKeepsTheInputUntilReturnOrEscape() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let input = HeadlessHistoryInput(session: fixture.session)
        defer { input.close() }
        var quantity = "4"
        var accepted: [String] = []
        var cancellations = 0
        let host = NSHostingView(
            rootView: InventoryStackCount(
                value: Binding(get: { quantity }, set: { quantity = $0 }), editing: true, begin: {},
                accept: { accepted.append(quantity) }, cancel: { cancellations += 1 }))
        host.frame = .init(x: 20, y: 20, width: 120, height: 32)
        let next = NSTextField(string: "Next field")
        next.frame = .init(x: 144, y: 20, width: 120, height: 32)
        input.root.addSubview(host)
        input.root.addSubview(next)
        func fields() -> [NSTextField] { input.descendants(host).compactMap { $0 as? NSTextField }.filter(\.isEditable) }
        await input.settle(until: { !fields().isEmpty })
        let field = try XCTUnwrap(fields().first)

        XCTAssertTrue(input.window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        try input.key("6", code: 22)
        await input.settle(until: { quantity == "6" })
        XCTAssertTrue(input.window.makeFirstResponder(next))
        await input.settle(until: { field.currentEditor() == nil && next.currentEditor() != nil })
        XCTAssertEqual(quantity, "6")
        XCTAssertTrue(accepted.isEmpty)
        XCTAssertEqual(cancellations, 0)

        XCTAssertTrue(input.window.makeFirstResponder(field))
        try input.key("\r", code: ViewportKey.enter)
        await input.settle(until: { !accepted.isEmpty })
        XCTAssertEqual(accepted, ["6"])
        XCTAssertTrue(input.window.makeFirstResponder(field))
        try input.key("\u{1b}", code: ViewportKey.escape)
        await input.settle(until: { cancellations == 1 })
        XCTAssertEqual(accepted, ["6"])
        XCTAssertEqual(cancellations, 1)
        await fixture.session.shutdown()
    }

    func testFocusMenuAndUnmountFinishInputAndLateReleaseCannotAffectANewDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let input = HeadlessHistoryInput(session: session)
        defer { input.close() }
        await input.settle()
        let count = editing.editHistory.cursor
        for name in [NSWindow.didResignKeyNotification, NSMenu.didEndTrackingNotification, NSApplication.didResignActiveNotification] {
            try input.keyEvent(.keyDown, text: "w", code: ViewportKey.w)
            editing.brushModel.brushHeight += 1
            await input.settle()
            XCTAssertEqual(editing.editHistory.cursor, count)
            let object: Any =
                name == NSWindow.didResignKeyNotification ? input.window : name == NSMenu.didEndTrackingNotification ? NSMenu() : NSApplication.shared
            NotificationCenter.default.post(name: name, object: object)
            await input.settle(until: { editing.editHistory.cursor == count })
            XCTAssertEqual(editing.editHistory.cursor, count)
            try input.keyEvent(.keyUp, text: "w", code: ViewportKey.w)
            await input.settle()
            XCTAssertEqual(editing.editHistory.cursor, count)
        }
        try input.keyEvent(.keyDown, text: "w", code: ViewportKey.w)
        editing.brushModel.brushHeight += 1
        input.historyHost.rootView = AnyView(EmptyView())
        await input.settle(until: { editing.editHistory.cursor == count })
        XCTAssertEqual(editing.editHistory.cursor, count)
        input.historyHost.rootView = AnyView(EditorHistoryInput(session: session))
        await input.settle()
        try input.verifyMounted()
        try input.keyEvent(.keyDown, text: "w", code: ViewportKey.w)
        session.open(fixture.file, preparedMaterials: editing.exportMaterials)
        await session.waitForOpening()
        await input.settle()
        let current = try XCTUnwrap(session.editing)
        XCTAssertFalse(current === editing)
        try input.keyEvent(.keyUp, text: "w", code: ViewportKey.w)
        try input.mouse(.leftMouseUp, at: .init(x: 10, y: 150))
        await input.settle()
        XCTAssertTrue(current.editHistory.presentation.entries.isEmpty)
        session.camera.position = SIMD3(2, 1, 2)
        input.window.makeFirstResponder(input.viewport)
        input.viewport.updateInput(modifiers: [])
        try input.key("1", code: ViewportKey.cornerA)
        await input.settle()
        XCTAssertEqual(current.cornerA, .init(x: 2, y: 1, z: 2))
        XCTAssertEqual(current.editHistory.cursor, 0)
        await session.shutdown()
    }
}

@MainActor private final class HeadlessHistoryInput {
    let session: DocumentSession
    let window: HeadlessHistoryWindow
    let root: NSView
    let viewport: MetalViewport
    let historyHost: NSHostingView<AnyView>
    private var eventNumber = 0
    private weak var mouseReceiver: NSView?

    init(session: DocumentSession) {
        self.session = session
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        window = HeadlessHistoryWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        root = NSView(frame: frame)
        historyHost = NSHostingView(rootView: AnyView(EditorHistoryInput(session: session)))
        historyHost.frame = frame
        root.addSubview(historyHost)
        viewport = MetalViewport(session: session)
        viewport.frame = frame
        root.addSubview(viewport)
        window.contentView = root
        window.makeFirstResponder(viewport)
        session.startSelecting()
        session.editing?.setApplyImmediately(false)
        viewport.updateInput(modifiers: [])
    }

    func verifyMounted() throws {
        let view = try XCTUnwrap(descendants(historyHost).compactMap { $0 as? EditorHistoryInput.InputView }.first)
        XCTAssertTrue(view.window === window)
        XCTAssertTrue(view.session === session)
        XCTAssertFalse(window.isVisible)
    }

    func frameSelection() {
        session.camera.position = SIMD3(12, 12, -15)
        session.camera.yaw = 30
        session.camera.pitch = 30
        viewport.updateInput(modifiers: [])
        viewport.updateGizmo(camera: CameraSnapshot(position: session.camera.position, forward: session.camera.forward, aspect: 4 / 3, inputAt: nil))
    }

    func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws {
        sendMouse(try mouseEvent(type, at: point))
    }

    func click(at point: CGPoint) throws {
        try mouse(.leftMouseDown, at: point)
        try mouse(.leftMouseUp, at: point)
    }

    func trackedClick(at point: CGPoint) throws {
        let down = try mouseEvent(.leftMouseDown, at: point)
        let up = try mouseEvent(.leftMouseUp, at: point)
        NSApplication.shared.postEvent(up, atStart: true)
        sendMouse(down)
        if let pending = NSApplication.shared.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) {
            sendMouse(pending)
        }
        mouseReceiver = nil
    }

    private func mouseEvent(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
        eventNumber += 1
        return try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: eventNumber, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }

    func key(_ text: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
        try keyEvent(.keyDown, text: text, code: code, modifiers: modifiers)
        try keyEvent(.keyUp, text: text, code: code, modifiers: modifiers)
    }

    func keyEvent(_ type: NSEvent.EventType, text: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        send(event)
    }

    private func send(_ event: NSEvent) {
        let delivered = window.deliveredEvents
        let workspaceKey = event.type == .keyDown && (event.keyCode == ViewportKey.tab || event.keyCode == ViewportKey.escape)
        let editingText = window.firstResponder is NSTextView
        NSApplication.shared.sendEvent(event)
        if window.deliveredEvents == delivered, !workspaceKey || editingText { window.sendEvent(event) }
    }

    private func sendMouse(_ event: NSEvent) {
        NSApplication.shared.sendEvent(event)
        switch event.type {
        case .leftMouseDown:
            mouseReceiver = root.hitTest(root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
            mouseReceiver?.mouseDown(with: event)
        case .leftMouseDragged: mouseReceiver?.mouseDragged(with: event)
        case .leftMouseUp:
            mouseReceiver?.mouseUp(with: event)
            mouseReceiver = nil
        case .mouseMoved: viewport.mouseMoved(with: event)
        default: break
        }
    }

    func command(_ prefix: String, section: String) throws {
        let controller = ApplicationMenu(session: session)
        let menu = try XCTUnwrap(controller.root.items.first { $0.title == section }?.submenu)
        controller.menuWillOpen(menu)
        let item = try XCTUnwrap(menu.items.first { $0.title.hasPrefix(prefix) })
        XCTAssertTrue((item as? NSMenuItemValidation)?.validateMenuItem(item) == true)
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
    }

    func settle(until ready: (@MainActor () -> Bool)? = nil) async {
        root.layoutSubtreeIfNeeded()
        await session.editing?.waitForAction()
        await session.editing?.waitForSelection()
        await session.editing?.previewWork.wait()
        await waitForLayout(root, when: ready)
    }

    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    func close() {
        XCTAssertFalse(window.isVisible)
        historyHost.rootView = AnyView(EmptyView())
        window.contentView = nil
        window.close()
    }
}

@MainActor private final class HeadlessHistoryWindow: NSWindow {
    private(set) var deliveredEvents = 0
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if place == .out { super.order(place, relativeTo: otherWin) }
    }
    override func sendEvent(_ event: NSEvent) {
        deliveredEvents += 1
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved: break
        default: super.sendEvent(event)
        }
    }
}

@MainActor private final class HistoryControlAction: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func invoke(_ sender: Any?) { action() }
}

@MainActor private final class HistoryTrackingControl: NSControl {
    override func mouseDown(with event: NSEvent) {
        guard let up = NSApplication.shared.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .eventTracking, dequeue: true), up.window === window else {
            return
        }
        sendAction(action, to: target)
    }
}
