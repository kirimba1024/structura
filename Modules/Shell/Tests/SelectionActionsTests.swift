import AppKit
import Editing
import Formats
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SelectionActionsTests: XCTestCase {
    func testAccessKeepsTheSelectedTargetAndRejectsTextModifiersRepeatsAndStaleClicks() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        editing.select(BlockSelection(.zero, .init(x: 63, y: 3, z: 7)))
        let selected = editing.selection
        let revision = await editing.document.revision
        let original = try Data(contentsOf: fixture.file)
        let camera = session.cameraPresentation
        let viewport = MetalViewport(session: session)
        let window = SelectionActionsInputWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1040, height: 480), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = viewport
        defer {
            window.contentView = nil
            window.close()
        }
        viewport.frame = window.contentView?.bounds ?? .zero
        window.makeFirstResponder(viewport)
        viewport.updateInput(modifiers: [])
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(), editingText: true))
        for flags: NSEvent.ModifierFlags in [.shift, .control, .option, .command] {
            XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(flags: flags)))
        }
        XCTAssertNil(session.currentSelectionActions)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key()))
        let context = try XCTUnwrap(session.currentSelectionActions)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(repeating: true)))
        XCTAssertEqual(session.currentSelectionActions?.origin, context.origin)
        XCTAssertNil(session.activeDataContext)
        session.escapeWorkspace()
        XCTAssertNil(session.currentSelectionActions)
        viewport.rightMouseDown(with: try mouse(.rightMouseDown, window: window))
        XCTAssertNil(session.currentSelectionActions)
        viewport.rightMouseUp(with: try mouse(.rightMouseUp, window: window))
        XCTAssertNotNil(session.currentSelectionActions)
        XCTAssertEqual(editing.selection, selected)
        XCTAssertEqual(session.cameraPresentation, camera)
        session.closeSelectionActions()
        viewport.rightMouseDown(with: try mouse(.rightMouseDown, window: window))
        viewport.rightMouseDragged(with: try mouse(.rightMouseDragged, window: window, offset: 12))
        viewport.rightMouseUp(with: try mouse(.rightMouseUp, window: window, offset: 12))
        XCTAssertNil(session.currentSelectionActions)
        XCTAssertEqual(editing.selection, selected)
        viewport.rightMouseDown(with: try mouse(.rightMouseDown, window: window))
        editing.choose(.init(x: 4, y: 0, z: 1), extending: false)
        viewport.rightMouseUp(with: try mouse(.rightMouseUp, window: window))
        XCTAssertNil(session.currentSelectionActions)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testMenuStaysFixedAndClosingKeepsPreviewAndDocumentHistory() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        session.toggleSelectionActions()
        let context = try XCTUnwrap(session.currentSelectionActions)
        session.camera.position += SIMD3(50, 0, 0)
        XCTAssertEqual(session.currentSelectionActions?.origin, context.origin)
        session.setApplyImmediately(false)
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position.x = 8.125
        session.entityTransform.update(pose, in: session)
        let preview = try XCTUnwrap(editing.preview?.displayedEntity)
        let history = editing.statusModel.history.entries.count
        session.escapeWorkspace()
        XCTAssertNil(session.currentSelectionActions)
        XCTAssertEqual(editing.preview?.displayedEntity, preview)
        XCTAssertEqual(editing.statusModel.history.entries.count, history)
        XCTAssertFalse(editing.hasUnsavedChanges)
        session.toggleSelectionActions()
        XCTAssertNotNil(session.currentSelectionActions)
        editing.select(BlockSelection(.zero, .zero))
        XCTAssertNil(session.currentSelectionActions)
        await session.shutdown()
    }

    func testLayoutKeepsTheMenuAndButtonAccessibleAtEdgesAndAwayFromAvailableTargets() {
        for viewport in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            let bounds = CGRect(x: 48, y: 72, width: viewport.width - 376, height: viewport.height - 80)
            for target in [
                CGRect(x: bounds.minX, y: bounds.minY, width: 32, height: 32),
                CGRect(x: bounds.maxX - 32, y: bounds.minY, width: 32, height: 32),
                CGRect(x: bounds.minX, y: bounds.maxY - 32, width: 32, height: 32),
                CGRect(x: bounds.maxX - 32, y: bounds.maxY - 32, width: 32, height: 32),
                CGRect(x: bounds.midX - 16, y: bounds.midY - 16, width: 32, height: 32),
            ] {
                for size in [CGSize(width: 28, height: 28), CGSize(width: 300, height: 220)] {
                    let frame = SelectionActionsLayout.frame(near: target, size: size, in: bounds, excluding: [])
                    XCTAssertTrue(bounds.contains(frame))
                    XCTAssertFalse(frame.intersects(target))
                    XCTAssertEqual(frame.size, size)
                }
            }
            XCTAssertTrue(bounds.contains(SelectionActionsLayout.frame(near: nil, size: CGSize(width: 300, height: 220), in: bounds, excluding: [])))
        }
    }

    func testEachTargetUsesOneContextWithoutASidebarAndDoesNotChangeTheFixture() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:skeleton", size: SIMD3(64, 8, 8))
        defer { fixture.remove() }
        let third = try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:cow"), "UUID": .ints([1, 2, 3, 4]), "Pos": .list(type: 6, [.double(9.25), .double(1), .double(2.5)]),
                        ])
                    ])
            ).first)
        var value = fixture.value
        value.entities = (value.entities ?? []) + [third.data]
        try StructureFormat.write(value, to: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        let source = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        let entities = try WorldEntity.read(.list(type: 10, value.entities ?? []))
        for kind in ["block", "region", "entity", "container", "group"] {
            session.closeSelectionActions()
            switch kind {
            case "region": editing.select(BlockSelection(.zero, .init(x: 63, y: 3, z: 7)))
            case "entity": editing.select(try XCTUnwrap(entities.first))
            case "container": editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
            case "group": try await editing.selectEntities(entities)
            default: editing.choose(.init(x: 10, y: 0, z: 1), extending: false)
            }
            await editing.waitForSelection()
            if kind == "entity", let entity = editing.selectedEntity {
                session.camera.position = entity.position + SIMD3(0, 1, -8)
                session.camera.yaw = 0
                session.camera.pitch = 0
            }
            for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
                session.sceneViewportSize = size
                session.closeSelectionActions()
                session.toggleSelectionActions()
                let host = NSHostingView(
                    rootView: WorkspaceOverlays(session: session, editing: editing).font(Appearance.body)
                        .buttonStyle(PixelButtonStyle()).hoverHints())
                let window = SelectionActionsInputWindow(
                    contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer {
                    window.contentView = nil
                    window.close()
                }
                host.frame = CGRect(origin: .zero, size: size)
                try await settle(host)
                XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
                let frame = try XCTUnwrap(session.sceneOverlayFrames["overlay.selection-actions.panel"], kind)
                XCTAssertTrue(host.bounds.contains(frame), "\(kind) · \(frame)")
                let titles = descendants(host).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
                XCTAssertFalse(titles.contains { $0.hasPrefix("Close selection actions") })
                if kind == "entity" { XCTAssertTrue(titles.contains { $0.hasPrefix("Equipment\n") }) }
                if kind == "container" { XCTAssertTrue(titles.contains { $0.hasPrefix("Inventory\n") }) }
                if kind == "region" { XCTAssertTrue(titles.contains { $0.hasPrefix("Data · Block at A\n") }) }
                if kind == "group" { XCTAssertFalse(titles.contains { $0.hasPrefix("Equipment\n") || $0.hasPrefix("Properties and data\n") }) }
                if kind != "group" {
                    let hints = descendants(host).compactMap { $0 as? HoverHintTarget }
                    XCTAssertFalse(titles.contains { $0.hasPrefix("More selection actions\n") })
                    for name in ["Export structure", "Export 3D model", "Raw NBT"] {
                        let matches = hints.filter { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true }
                        XCTAssertEqual(matches.count, 1, "\(kind) · \(name)")
                        let hint = try XCTUnwrap(matches.first)
                        XCTAssertEqual(hint.toolTip, hint.accessibilityHelp())
                    }
                    let first = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Move\n") == true })
                    func top(_ rect: CGRect) -> CGFloat { host.isFlipped ? rect.minY : host.bounds.height - rect.maxY }
                    let firstTop = top(first.convert(first.bounds, to: host))
                    let cells = hints.map { $0.convert($0.bounds, to: host) }.filter {
                        frame.contains($0) && abs($0.width - 28) < 0.5 && abs($0.height - 28) < 0.5 && top($0) >= firstTop - 0.5
                    }
                    let rows = Dictionary(grouping: cells) { Int((top($0) - firstTop).rounded()) }
                    let offsets = rows.keys.sorted()
                    for (a, b) in zip(offsets, offsets.dropFirst()) { XCTAssertEqual(b - a, 32, kind) }
                    for row in rows.values {
                        let ordered = row.sorted { $0.minX < $1.minX }
                        for (a, b) in zip(ordered, ordered.dropFirst()) { XCTAssertEqual(b.minX - a.maxX, 4, accuracy: 0.5, kind) }
                    }
                }
                if kind == "entity", size.width == 1040 {
                    let selected = editing.selectionRequest
                    let target = session.selectionActionsTarget
                    session.closeSelectionActions()
                    try await settle(host)
                    try verifyActionsButtonHit(in: host, session: session)
                    session.toggleSelectionActions()
                    try await settle(host)
                    XCTAssertEqual(session.currentSelectionActions?.target, target)
                    let button = try XCTUnwrap(session.sceneOverlayFrames["overlay.selection-actions.button"])
                    let menu = try XCTUnwrap(session.sceneOverlayFrames["overlay.selection-actions.panel"])
                    XCTAssertEqual(button.size, CGSize(width: 28, height: 28))
                    XCTAssertFalse(button.intersects(menu))
                    try verifyActionsButtonHit(in: host, session: session)
                    session.toggleSelectionActions()
                    try await settle(host)
                    XCTAssertNil(session.currentSelectionActions)
                    XCTAssertEqual(editing.selectionRequest, selected)
                    session.toggleSelectionActions()
                    try await settle(host)
                }
                for scale in [1, 2] {
                    let bitmap = NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
                    let image = try XCTUnwrap(bitmap)
                    image.size = size
                    host.cacheDisplay(in: host.bounds, to: image)
                    XCTAssertEqual(image.pixelsWide, Int(size.width) * scale)
                    if kind == "entity", size.width == 1040, scale == 1 {
                        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(
                            to: URL(fileURLWithPath: "/private/tmp/structura-selection-actions.png"))
                    }
                }
            }
        }
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testEntityReturnCreatesOneMoveAndStaleInputCannotMoveAnotherEntity() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        let entities = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
        let first = try XCTUnwrap(entities.first)
        let second = try XCTUnwrap(entities.last)
        editing.select(first)
        session.setApplyImmediately(true)
        session.toggleSelectionActions()
        let target = try XCTUnwrap(session.selectionActionsTarget)
        let host = NSHostingView(rootView: EntityTransformPanel(session: session, compact: true, target: target))
        let window = SelectionActionsInputWindow(
            contentRect: CGRect(x: 0, y: 0, width: 284, height: 120), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = CGRect(x: 0, y: 0, width: 284, height: 120)
        defer {
            window.contentView = nil
            window.close()
        }
        try await settle(host)
        let field = try xField(in: host)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("8.125", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await settle(host)
        await editing.settleCurrentAction()
        XCTAssertEqual(
            editing.selectedEntity?.position.x ?? 0, 8.125, accuracy: 0.0001,
            "Field \(field.accessibilityLabel() ?? "nil") = \(field.stringValue), editor = \(editor.string), target = \(session.selectionActionsTarget == target), preview = \(editing.preview?.displayedEntity?.position.description ?? "nil"), status = \(editing.statusModel.message)"
        )
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(editing.selectedEntity?.data["CustomCow"], .long(42))
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity?.position, first.position)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity?.position.x ?? 0, 8.125, accuracy: 0.0001)
        _ = try await editing.document.save()
        let reopened = try StructureFormat.read(fixture.file)
        XCTAssertTrue(WorldEntity.read(.list(type: 10, reopened.entities ?? [])).contains { $0.position.x == 8.125 && $0.data["CustomCow"] == .long(42) })
        editing.select(first)
        host.rootView = EntityTransformPanel(session: session, compact: true, target: try XCTUnwrap(session.selectionActionsTarget))
        try await settle(host)
        let nextField = try xField(in: host)
        XCTAssertTrue(window.makeFirstResponder(nextField))
        let nextEditor = try XCTUnwrap(nextField.currentEditor() as? NSTextView)
        nextEditor.insertText("25.5", replacementRange: NSRange(location: 0, length: nextEditor.string.utf16.count))
        editing.select(second)
        nextEditor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await settle(host)
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.selectedEntity, second)
        XCTAssertNil(editing.preview)
        let finalHistory = await editing.document.history()
        XCTAssertEqual(finalHistory.entries.count, 1)
        await session.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private func verifyActionsButtonHit(in host: NSView, session: DocumentSession) throws {
        let frame = try XCTUnwrap(session.sceneOverlayFrames["overlay.selection-actions.button"])
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let hit = try XCTUnwrap(host.hitTest(host.convert(point, to: host.superview)))
        let viewport = try XCTUnwrap(descendants(host).compactMap { $0 as? MetalViewport }.first)
        XCTAssertFalse(hit === viewport || hit.isDescendant(of: viewport))
        XCTAssertFalse(viewport.pointsAtScene(host.convert(point, to: nil)))
        let hint = try XCTUnwrap(
            descendants(host).compactMap { $0 as? HoverHintTarget }.first { $0.accessibilityHelp()?.hasPrefix("Selection actions · I\n") == true })
        let hintFrame = hint.convert(hint.bounds, to: host)
        XCTAssertEqual(hintFrame.minX, frame.minX, accuracy: 0.5)
        XCTAssertEqual(hintFrame.minY, frame.minY, accuracy: 0.5)
        XCTAssertEqual(hintFrame.size, frame.size)
    }

    private func xField(in host: NSView) throws -> NSTextField {
        let fields = descendants(host).compactMap { $0 as? NSTextField }.filter(\.isEditable)
        return try XCTUnwrap(
            fields.sorted {
                let a = $0.convert($0.bounds, to: host)
                let b = $1.convert($1.bounds, to: host)
                return abs(a.minY - b.minY) > 1 ? a.minY < b.minY : a.minX < b.minX
            }.first)
    }

    private func settle(_ host: NSView) async throws {
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func key(flags: NSEvent.ModifierFlags = [], repeating: Bool = false) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil,
                characters: "i", charactersIgnoringModifiers: "i", isARepeat: repeating, keyCode: ViewportKey.individual))
    }

    private func mouse(_ type: NSEvent.EventType, window: NSWindow, offset: CGFloat = 0) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: 500 + offset, y: 240), modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
    }
}

@MainActor private final class SelectionActionsInputWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
