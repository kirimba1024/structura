import AppKit
import Editing
import Maps
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolatedWorkspaceChromeTests: XCTestCase {
    func testIsolatedRegionsAndEntitiesKeepLocalActionsWithoutWorldMapsOrCameraReadouts() async throws {
        for entityOnly in [false, true] {
            let fixture = try EditorFeedbackFixture(entityID: "minecraft:skeleton")
            defer { fixture.remove() }
            await fixture.open()
            let parent = fixture.session
            let source = try XCTUnwrap(parent.editing)
            if !entityOnly {
                try await layout(parent, size: CGSize(width: 1040, height: 480), name: "source-world-chrome") { host in
                    let controls = self.descendants(host)
                    let hints = self.hints(host)
                    XCTAssertEqual(controls.filter { $0 is MapScrollInput.Control }.count, 3)
                    XCTAssertEqual(hints.filter { $0.hasPrefix("Camera ") }.count, 5)
                    XCTAssertTrue(hints.contains { $0.hasPrefix("Fly · Tab\n") })
                }
                source.select(.init(.zero, .init(x: 7, y: 2, z: 7)))
            } else {
                let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
                source.select(entity)
                await source.waitForSelection()
            }
            parent.isolateSelection()
            await parent.workshop.waitUntilReady()
            let child = try XCTUnwrap(parent.workshop.activeEditor)
            let editing = try XCTUnwrap(child.editing)
            XCTAssertTrue(child.isIsolatedWorkspace)
            XCTAssertFalse(child === parent)
            for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
                for tool in [PointerTool.select, .paint] {
                    child.chooseIsolateTool(tool)
                    try await layout(child, size: size, name: "isolated-\(entityOnly ? "entity" : "region")-\(Int(size.width))-\(tool)") { host in
                        XCTAssertFalse(host.window?.toolbar?.items.contains { $0.itemIdentifier.rawValue == "returnToSource" } == true)
                        XCTAssertTrue(host.window?.toolbar?.items.contains { $0.itemIdentifier.rawValue == "rooms" } == true)
                        let controls = self.descendants(host)
                        let hints = self.hints(host)
                        XCTAssertFalse(controls.contains { $0 is MapScrollInput.Control || $0 is MapMetalView })
                        XCTAssertFalse(controls.contains { $0 is IsolateProjectionCanvas })
                        XCTAssertTrue(hints.contains { $0.hasPrefix("Fly · Tab\n") })
                        for prefix in ["Camera ", "Dimension\n", "Lighting\n", "World lighting\n"] {
                            XCTAssertFalse(hints.contains { $0.hasPrefix(prefix) }, prefix)
                        }
                        for prefix in ["Save structure", "Undo", "Select\n", "Paint\n", "Erase\n", "World\n", "Isolate\n", "Jigsaw\n"] {
                            let matches = controls.compactMap { $0 as? HoverHintTarget }.filter { $0.accessibilityHelp()?.hasPrefix(prefix) == true }
                            XCTAssertFalse(matches.isEmpty, prefix)
                            for target in matches {
                                let canvas = host.window?.contentView?.superview ?? host
                                XCTAssertTrue(canvas.bounds.contains(target.convert(target.bounds, to: canvas)), prefix)
                            }
                        }
                        XCTAssertFalse(WorkspaceDocumentContext(session: child, editing: editing).subtitle.contains("Same document"))
                    }
                    XCTAssertEqual(child.preferences.sidebarWidth, Appearance.panelWidth)
                    XCTAssertFalse(child.maps.shown)
                    XCTAssertTrue(parent.editing === source)
                }
            }
            if !entityOnly {
                WorkspaceToolCommand.projections.perform(in: child)
                XCTAssertEqual(child.toolWorkspace, .projections)
                try await layout(child, size: CGSize(width: 1040, height: 480), name: "isolate-floating-projections") { host in
                    let panel = try XCTUnwrap(child.sceneOverlayFrames["overlay.context"])
                    XCTAssertEqual(panel.origin, CGPoint(x: 8, y: 8))
                    XCTAssertTrue(self.descendants(host).contains { $0 is WorkspacePanelDragHandle })
                    XCTAssertTrue(self.hints(host).contains { $0.hasPrefix("Close projections controls\n") })
                }
                WorkspaceToolCommand.projections.perform(in: child)
                XCTAssertNil(child.toolWorkspace)
                XCTAssertFalse(child.toolControlsShown)
            }
            await parent.shutdown()
        }
    }

    func testWorldMapEntriesAndCameraChangesDoNotStartMapsInIsolation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        source.select(.init(.zero, .init(x: 7, y: 2, z: 7)))
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let child = try XCTUnwrap(parent.workshop.activeEditor)
        let viewport = MetalViewport(session: child)
        child.toggleMap()
        XCTAssertFalse(child.maps.shown)
        child.openMap(.north)
        XCTAssertFalse(child.maps.shown)
        child.showWorkspace(.map(.top))
        XCTAssertFalse(child.maps.shown)
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: "m",
                charactersIgnoringModifiers: "m", isARepeat: false, keyCode: ViewportKey.map))
        _ = viewport.handleWorkspaceKey(with: event)
        XCTAssertFalse(child.maps.shown)
        XCTAssertTrue(child.showsScene)
        XCTAssertTrue(parent.workshop.activeEditor === child)
        for offset in [SIMD3<Double>(100, 30, -100), SIMD3<Double>(-300, 20, 250)] {
            child.camera.position += offset
            child.updateMap(force: true)
            child.toggleSidePanels()
        }
        await child.maps.waitUntilIdle()
        let data = try await child.maps.diagnostics()
        let maps = try JSONDecoder().decode(MapDiagnostics.self, from: data)
        XCTAssertNil(maps.surface)
        XCTAssertNil(maps.north)
        XCTAssertNil(maps.east)
        XCTAssertNil(maps.expanded)
        XCTAssertNil(maps.history)
        XCTAssertEqual(maps.retainedSources, 0)
        XCTAssertEqual(maps.volumeDecodes, 0)
        await parent.shutdown()
    }

    func testNativeMenusKeepLocalEditingAndRejectPreviousWorldActions() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        let menus = ApplicationMenu(session: parent)
        let view = try XCTUnwrap(menus.root.item(withTitle: "View")?.submenu)
        let world = try XCTUnwrap(menus.root.item(withTitle: "World")?.submenu)
        let blocks = try XCTUnwrap(menus.root.item(withTitle: "Tools")?.submenu)
        let previous = try XCTUnwrap(view.item(withTitle: "Open map (M)"))
        let previousAction = try XCTUnwrap(previous.action)
        source.select(.init(.zero, .init(x: 7, y: 2, z: 7)))
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let child = try XCTUnwrap(parent.workshop.activeEditor)
        XCTAssertFalse(try XCTUnwrap(previous.target as? NSMenuItemValidation).validateMenuItem(previous))
        _ = previous.target?.perform(previousAction, with: previous)
        XCTAssertFalse(parent.maps.shown)
        XCTAssertFalse(child.maps.shown)
        for menu in [view, world, blocks] { menus.refresh(menu) }
        for title in ["Open map (M)", "Go to coordinates…", "Lighting…", "Water and lava fog", "Chunk columns", "Section grid"] {
            XCTAssertNil(view.item(withTitle: title), title)
        }
        XCTAssertEqual(world.items.map(\.title), ["Place in source"])
        XCTAssertNotNil(view.item(withTitle: "Frame selection (F)"))
        let paint = try XCTUnwrap(blocks.item(withTitle: PointerTool.paint.rawValue))
        let paintAction = try XCTUnwrap(paint.action)
        XCTAssertTrue(try XCTUnwrap(paint.target as? NSMenuItemValidation).validateMenuItem(paint))
        _ = paint.target?.perform(paintAction, with: paint)
        XCTAssertTrue(parent.workshop.activeEditor === child)
        XCTAssertEqual(child.selectedPointerTool, .paint)
        let editing = try XCTUnwrap(child.editing)
        editing.selectionModel.shape = .shell
        let edit = NSMenu()
        menus.edit(edit, textEditor: nil)
        let all = try XCTUnwrap(edit.item(withTitle: "Select all"))
        XCTAssertEqual(all.keyEquivalent, "a")
        XCTAssertEqual(all.keyEquivalentModifierMask, .command)
        _ = all.target?.perform(try XCTUnwrap(all.action), with: all)
        XCTAssertEqual(child.selectedPointerTool, .select)
        XCTAssertEqual(editing.selectionRequest?.selection, editing.documentBounds)
        XCTAssertEqual(editing.selectionRequest?.shape, .box)
        XCTAssertNil(editing.selectionRequest?.cells)
        let textEdit = NSMenu()
        menus.edit(textEdit, textEditor: NSTextView())
        XCTAssertEqual(textEdit.item(withTitle: "Select all")?.action, NSSelectorFromString("selectAll:"))
        XCTAssertTrue(parent.editing === source)
        XCTAssertNil(source.preview)
        await parent.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] {
        let chrome =
            view.window?.contentView === view
            ? (view.window?.toolbar?.items.compactMap(\.view) ?? []) + (view.window?.titlebarAccessoryViewControllers.map(\.view) ?? []) : []
        return [view] + (view.subviews + chrome).flatMap(descendants)
    }
    private func hints(_ view: NSView) -> [String] { descendants(view).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() } }

    private func layout(_ session: DocumentSession, size: CGSize, name: String, inspect: (NSView) throws -> Void) async throws {
        let host = NSHostingView(rootView: WorkspaceView(session: session).frame(width: size.width, height: size.height))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        window.setContentSize(size)
        await waitForLayout(
            window.contentView?.superview ?? host,
            when: {
                if session.isIsolatedWorkspace {
                    return window.toolbar?.items.contains { $0.itemIdentifier.rawValue == "rooms" } == true
                        && (session.toolWorkspace != .projections || session.sceneOverlayFrames["overlay.context"] != nil)
                }
                return self.descendants(host).contains { $0 is MapScrollInput.Control }
            })
        try inspect(host)
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
    }
}
