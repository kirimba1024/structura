import AppKit
import Editing
import Formats
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class NativeWorkspaceToolbarTests: XCTestCase {

    func testApplyModeKeepsOneNativeControlAndFixedEditActions() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let window = window()
        let controller = WorkspaceWindowToolbar(session: session)
        controller.attach(to: window)
        defer {
            controller.detach()
            window.close()
        }
        let item = try XCTUnwrap(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "editing" })
        let host = try XCTUnwrap(item.view)
        host.frame.size = host.fittingSize
        await waitForLayout(host)
        func choices(_ view: NSView) -> [NSPopUpButton] {
            (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(choices)
        }
        let mode = try XCTUnwrap(choices(host).first { $0.accessibilityLabel() == "Apply mode" })
        let actionTitles = ["Save structure ·", "Apply · Return", "Cancel preview · Esc"]
        let menuTitles = ["Save", "Apply", "Cancel"]
        let previewWidth = host.fittingSize.width
        let initialActions = try actionFrames(in: host, titles: actionTitles)
        for immediate in [true, false, true, false] {
            mode.selectItem(at: immediate ? 1 : 0)
            XCTAssertTrue(mode.sendAction(try XCTUnwrap(mode.action), to: mode.target))
            XCTAssertEqual(editing.brushModel.applyImmediately, immediate)
            controller.refresh()
            for _ in 0..<3 {
                host.frame.size = host.fittingSize
                await waitForLayout(host)
                XCTAssertTrue(item.view === host)
                XCTAssertTrue(choices(host).contains { $0 === mode })
                XCTAssertEqual(mode.titleOfSelectedItem, immediate ? "Immediate" : "Preview")
                XCTAssertEqual(mode.itemArray.map(\.state), immediate ? [.off, .on] : [.on, .off])
            }
            XCTAssertEqual(host.fittingSize.width, previewWidth, accuracy: 0.5)
            XCTAssertEqual(try actionFrames(in: host, titles: actionTitles), initialActions)
            let menu = try commands(controller)
            XCTAssertEqual(menu.items.map(\.title).filter(menuTitles.contains), menuTitles)
            XCTAssertFalse(available(try XCTUnwrap(menu.item(withTitle: "Apply"))))
            XCTAssertFalse(available(try XCTUnwrap(menu.item(withTitle: "Cancel"))))
            let rect = mode.convert(mode.bounds, to: host)
            XCTAssertGreaterThanOrEqual(rect.minY, Appearance.grid / 2 - 0.5)
            XCTAssertLessThanOrEqual(rect.maxY, host.bounds.height - Appearance.grid / 2 + 0.5)
            XCTAssertEqual(rect.height, Appearance.controlHeight, accuracy: 0.5)
        }
        await session.shutdown()
    }

    func testReusingTheAttachmentRebindsItsSessionAndRetiresThePreviousMenu() async throws {
        let first = try EditorFeedbackFixture()
        let second = try EditorFeedbackFixture()
        defer {
            first.remove()
            second.remove()
        }
        await first.open()
        await second.open()
        let firstEditing = try XCTUnwrap(first.session.editing)
        let secondEditing = try XCTUnwrap(second.session.editing)
        for editing in [firstEditing, secondEditing] {
            editing.perform { document, id in
                try await document.fill(.init(.zero, .zero), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
            }
            await editing.waitForAction()
            XCTAssertTrue(editing.hasUnsavedChanges)
        }
        let window = window()
        defer {
            window.contentView = nil
            window.close()
        }
        let host = NSHostingView(rootView: AnyView(WorkspaceToolbarAttachment(session: first.session)))
        window.contentView = host
        await settle(window, when: { window.toolbar != nil })
        let previous = try XCTUnwrap(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "editing" }?.menuFormRepresentation?.submenu)
        let oldUndo = try item(starting: "Undo", in: previous)
        XCTAssertTrue(available(oldUndo))
        host.rootView = AnyView(WorkspaceToolbarAttachment(session: second.session))
        await settle(
            window,
            when: {
                window.toolbar != nil && window.toolbar?.items.first { $0.itemIdentifier.rawValue == "editing" }?.menuFormRepresentation?.submenu !== previous
            })
        let current = try XCTUnwrap(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "editing" }?.menuFormRepresentation?.submenu)
        let newUndo = try item(starting: "Undo", in: current)
        XCTAssertFalse(available(oldUndo))
        XCTAssertTrue(available(newUndo))
        current.performActionForItem(at: current.index(of: newUndo))
        await secondEditing.waitForAction()
        XCTAssertFalse(secondEditing.hasUnsavedChanges)
        XCTAssertTrue(firstEditing.hasUnsavedChanges)
        await first.session.shutdown()
        await second.session.shutdown()
    }

    func testRetiringAnAnchorBeforeLayoutPreventsLateToolbarInstallation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let window = window()
        defer {
            window.contentView = nil
            window.close()
        }
        let controller = WorkspaceWindowToolbar(session: fixture.session)
        let anchor = WorkspaceToolbarAnchor()
        anchor.toolbar = controller
        anchor.session = fixture.session
        window.contentView = anchor
        anchor.attachToolbar()
        XCTAssertNil(window.toolbar)
        anchor.cancelAttachment()
        anchor.toolbar = nil
        anchor.session = nil
        await settle(window)
        XCTAssertNil(window.toolbar)
        XCTAssertTrue(window.titlebarAccessoryViewControllers.isEmpty)
        controller.detach()
        await fixture.session.shutdown()
    }

    func testAttachmentFollowsTheHostedWorkspaceAndRemovesItsChrome() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let window = window()
        defer {
            window.contentView = nil
            window.close()
        }
        let host = NSHostingView(rootView: AnyView(WorkspaceToolbarAttachment(session: fixture.session)))
        window.contentView = host
        await settle(window, when: { window.toolbar != nil })
        let toolbar = try XCTUnwrap(window.toolbar)
        XCTAssertEqual(toolbar.items.map(\.itemIdentifier.rawValue), ["tools", "sections", "editing", "rooms", "view"])
        XCTAssertEqual(window.toolbarStyle, .unifiedCompact)
        XCTAssertEqual(window.titlebarAccessoryViewControllers.count, 1)
        host.rootView = AnyView(EmptyView())
        await settle(window, when: { window.toolbar == nil && window.titlebarAccessoryViewControllers.isEmpty })
        XCTAssertNil(window.toolbar)
        XCTAssertTrue(window.titlebarAccessoryViewControllers.isEmpty)
        await fixture.session.shutdown()
    }

    func testOverflowUsesTheSameUndoRedoApplyModeAndSaveOperations() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let window = window(width: 680)
        let controller = WorkspaceWindowToolbar(session: session)
        controller.attach(to: window)
        defer {
            controller.detach()
            window.close()
        }
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let state = BlockState(name: "minecraft:gold_block", properties: [:])
        editing.perform { document, id in try await document.fill(BlockSelection(point, point), with: state, id: id) }
        await editing.waitForAction()
        controller.refresh()
        var menu = try commands(controller)
        let undo = try item(starting: "Undo", in: menu)
        XCTAssertTrue(available(undo))
        menu.performActionForItem(at: menu.index(of: undo))
        await editing.waitForAction()
        XCTAssertFalse(editing.hasUnsavedChanges)
        controller.refresh()
        menu = try commands(controller)
        let redo = try item(starting: "Redo", in: menu)
        XCTAssertTrue(available(redo))
        menu.performActionForItem(at: menu.index(of: redo))
        await editing.waitForAction()
        XCTAssertTrue(editing.hasUnsavedChanges)
        controller.refresh()
        menu = try commands(controller)
        let mode = try item(starting: "Apply immediately", in: menu)
        let immediate = editing.brushModel.applyImmediately
        menu.performActionForItem(at: menu.index(of: mode))
        XCTAssertEqual(editing.brushModel.applyImmediately, !immediate)
        controller.refresh()
        menu = try commands(controller)
        let save = try XCTUnwrap(menu.item(withTitle: "Save"))
        XCTAssertTrue(save.toolTip?.hasPrefix("Save structure · ⌘S") == true)
        XCTAssertTrue(available(save))
        menu.performActionForItem(at: menu.index(of: save))
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point), state)
        XCTAssertFalse(editing.hasUnsavedChanges)
        await session.shutdown()
    }

    func testJigsawRemovesEditingCommandsAndRetainedOverflowStaysRetiredAfterReturning() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let window = window()
        let controller = WorkspaceWindowToolbar(session: session)
        controller.attach(to: window)
        defer {
            controller.detach()
            window.close()
        }
        let menu = try commands(controller)
        let mode = try item(starting: "Apply immediately", in: menu)
        let immediate = try XCTUnwrap(session.editing).brushModel.applyImmediately
        session.showJigsaw()
        await settle(window, when: { window.toolbar?.items.map(\.itemIdentifier.rawValue) == ["rooms"] })
        XCTAssertTrue(session.workshop.isJigsawRoom)
        XCTAssertEqual(window.toolbar?.items.map(\.itemIdentifier.rawValue), ["rooms"])
        XCTAssertTrue(window.titlebarAccessoryViewControllers.isEmpty)
        XCTAssertFalse(available(mode))
        menu.performActionForItem(at: menu.index(of: mode))
        XCTAssertEqual(session.editing?.brushModel.applyImmediately, immediate)
        session.showWorld()
        await settle(window, when: { window.toolbar?.items.contains { $0.itemIdentifier.rawValue == "editing" } == true })
        XCTAssertFalse(session.workshop.isJigsawRoom)
        XCTAssertTrue(available(try item(starting: "Apply immediately", in: commands(controller))))
        XCTAssertFalse(available(mode))
        await session.shutdown()
    }

    func testRetainedSaveCannotWriteAfterItsOwnerOrDocumentChanges() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let player = try PlayerSaveScenario(nested: false, rich: true)
        defer { player.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let window = window()
        let controller = WorkspaceWindowToolbar(session: session)
        controller.attach(to: window)
        defer {
            controller.detach()
            window.close()
        }
        editing.perform { document, id in
            try await document.fill(.init(.zero, .zero), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await editing.waitForAction()
        controller.refresh()
        let menu = try commands(controller)
        let save = try XCTUnwrap(menu.item(withTitle: "Save"))
        XCTAssertTrue(save.toolTip?.hasPrefix("Save structure · ⌘S") == true)
        XCTAssertTrue(available(save))
        let itemHost = try XCTUnwrap(controller.toolbar.items.first { $0.itemIdentifier.rawValue == "editing" }?.view)
        itemHost.frame.size = itemHost.fittingSize
        await waitForLayout(itemHost)
        let documentActions = try actionFrames(in: itemHost, titles: ["Save structure ·", "Apply · Return", "Cancel preview · Esc"])
        let bytes = try Data(contentsOf: fixture.file)
        session.players.world = player.world
        await session.players.reload()
        await session.players.choose(player.player.id)
        session.openPlayerDataEditor()
        session.players.text = try SNBT.encode(player.updated)
        await settle(
            window, when: { (try? self.commands(controller))?.item(withTitle: "Save")?.toolTip?.hasPrefix("Save player · ⌘S") == true })
        itemHost.frame.size = itemHost.fittingSize
        await waitForLayout(itemHost)
        XCTAssertEqual(try actionFrames(in: itemHost, titles: ["Save player ·", "Apply player changes", "Cancel player input"]), documentActions)
        XCTAssertEqual(session.saveOwner, .player(player.player.id))
        XCTAssertFalse(available(save))
        menu.performActionForItem(at: menu.index(of: save))
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertEqual(try Data(contentsOf: player.file), player.original)
        let playerSave = try XCTUnwrap(try commands(controller).item(withTitle: "Save"))
        XCTAssertTrue(playerSave.toolTip?.hasPrefix("Save player · ⌘S") == true)
        XCTAssertTrue(available(playerSave))
        session.open(fixture.file)
        await session.waitForOpening()
        await settle(window, when: { !self.available(save) })
        XCTAssertFalse(available(save))
        menu.performActionForItem(at: menu.index(of: save))
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    private func actionFrames(in host: NSView, titles: [String]) throws -> [CGRect] {
        func targets(_ view: NSView) -> [HoverHintTarget] {
            (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
        }
        let hints = targets(host)
        return try titles.map { title in
            let target = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(title) == true }, title)
            return target.convert(target.bounds, to: host)
        }
    }

    private func window(width: CGFloat = 1040) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: width, height: 480), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    private func settle(_ window: NSWindow, when ready: (@MainActor () -> Bool)? = nil) async {
        guard let view = window.contentView?.superview ?? window.contentView else {
            XCTFail("The toolbar window has no layout root")
            return
        }
        await waitForLayout(view, when: ready)
    }

    private func commands(_ controller: WorkspaceWindowToolbar) throws -> NSMenu {
        try XCTUnwrap(controller.toolbar.items.first { $0.itemIdentifier.rawValue == "editing" }?.menuFormRepresentation?.submenu)
    }

    private func item(starting title: String, in menu: NSMenu) throws -> NSMenuItem {
        try XCTUnwrap(menu.items.first { $0.title.hasPrefix(title) })
    }

    private func available(_ item: NSMenuItem) -> Bool {
        (item as? NSMenuItemValidation)?.validateMenuItem(item) == true
    }
}

@MainActor final class NativeWorkspaceToolbarLifetimeTests: XCTestCase {
    private var fixture: EditorFeedbackFixture?

    override func setUp() async throws {
        fixture = try EditorFeedbackFixture()
        await fixture?.open()
    }

    override func tearDown() async throws {
        await fixture?.session.shutdown()
        fixture?.remove()
        fixture = nil
    }

    func testBorderlessHostsDoNotInstallWindowCommands() throws {
        let session = try XCTUnwrap(fixture).session
        XCTAssertNotNil(session.editing)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let controller = WorkspaceWindowToolbar(session: session)
        controller.attach(to: window)
        XCTAssertNil(window.toolbar)
        controller.detach()
        window.close()
    }

    func testReplacementRetiresTheOldMenuAndPreservesTheNewToolbar() throws {
        let session = try XCTUnwrap(fixture).session
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1040, height: 480), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        weak var released: WorkspaceWindowToolbar?
        var first: WorkspaceWindowToolbar? = WorkspaceWindowToolbar(session: session)
        autoreleasepool { released = first }
        first?.attach(to: window)
        let menu = try XCTUnwrap(first?.toolbar.items.first { $0.itemIdentifier.rawValue == "editing" }?.menuFormRepresentation?.submenu)
        let mode = try XCTUnwrap(menu.item(withTitle: "Apply immediately"))
        let next = WorkspaceWindowToolbar(session: session)
        next.attach(to: window)
        first?.detach()
        first = nil
        XCTAssertNil(released)
        XCTAssertTrue(window.toolbar === next.toolbar)
        XCTAssertEqual(window.titlebarAccessoryViewControllers.count, 1)
        XCTAssertFalse((mode as? NSMenuItemValidation)?.validateMenuItem(mode) == true)
        next.detach()
    }
}
