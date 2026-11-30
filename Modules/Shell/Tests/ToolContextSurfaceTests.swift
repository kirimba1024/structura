import AppKit
import Document
import Editing
import Formats
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ToolContextSurfaceTests: XCTestCase {
    func testSceneButtonsAndChoicesHaveOpaqueSurfacesInBothThemes() async throws {
        for dark in [false, true] {
            let host = NSHostingView(
                rootView: AnyView(
                    ZStack(alignment: .topLeading) {
                        ContextBackdrop()
                        HStack(spacing: 4) {
                            IconActionButton("eraser", title: "Erase", detail: "Remove content.") {}
                            PixelIconToggle("cube", title: "Erase blocks", detail: "Include blocks.", isOn: .constant(true))
                            PixelPicker(title: "Brush shape", selection: .constant(BrushShape.sphere), values: BrushShape.allCases)
                            PixelIntegerField("Brush size", value: .constant(1), range: 1...17, detail: "Brush size.").frame(width: 64)
                        }.padding(8).environment(\.pixelOverlayControls, true)
                    }.font(Appearance.body).foregroundStyle(Appearance.ink)
                        .preferredColorScheme(dark ? .dark : .light).buttonStyle(PixelButtonStyle()).hoverHints()))
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 80), styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            defer {
                window.contentView = nil
                window.close()
            }
            host.frame = CGRect(x: 0, y: 0, width: 400, height: 80)
            await waitForLayout(host)
            let backdrop = try XCTUnwrap(descendants(host).compactMap { $0 as? ContextBackdropView }.first)
            for title in ["Erase\n", "Erase blocks\n", "Brush shape", "Brush size"] {
                let control = try target(title, in: host)
                let rect = control.convert(control.bounds, to: host)
                if title == "Erase\n" || title == "Erase blocks\n" {
                    XCTAssertEqual(rect.width, Appearance.controlHeight, accuracy: 0.5)
                    XCTAssertEqual(rect.height, Appearance.controlHeight, accuracy: 0.5)
                }
                backdrop.color = .systemGreen
                await waitForLayout(host)
                let first = try sample(host, rect: rect)
                backdrop.color = .systemPink
                await waitForLayout(host)
                XCTAssertEqual(try sample(host, rect: rect), first, title + (dark ? " dark" : " light"))
            }
        }
    }

    func testEveryToolContextHasAnOpaqueSurfaceAndKeepsItsPaddingOutOfTheScene() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 480), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            host.rootView = AnyView(EmptyView())
            window.contentView = nil
            window.close()
        }
        for mode in ["Erase", "Terrain", "Level", "Paint", "Stamp", "Paste", "Selection", "Data", "History", "Changed files", "Search", "Wiki"] {
            session.closeToolControls()
            session.choosePointerTool(.select)
            editing.cancel()
            editing.clear()
            editing.retainClipboard(nil)
            switch mode {
            case "Erase": session.choosePointerTool(.erase)
            case "Terrain", "Level":
                session.choosePointerTool(.terrain)
                editing.brushModel.terrainOperation = mode == "Level" ? .level : .raise
            case "Paint": session.choosePointerTool(.paint)
            case "Stamp", "Paste":
                session.choosePointerTool(.paint)
                editing.retainClipboard(fixture.value)
                editing.paste(stamping: mode == "Stamp")
                await editing.settleCurrentAction()
            case "Selection":
                editing.select(try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first))
                await editing.waitForSelection()
                session.toggleSelectionActions()
                session.selectionActions?.showsTransform = true
            case "Data":
                editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
                await editing.waitForSelection()
                session.openDataEditor()
                await editing.waitForDataChange()
            case "History": session.openTools(.history)
            case "Changed files": session.openTools(.changedFiles)
            case "Search": session.openSearch()
            case "Wiki": session.openWiki()
            default: XCTFail(mode)
            }
            for dark in [false, true] {
                for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
                    let name = "context-\(mode.lowercased())-\(dark ? "dark" : "light")-\(Int(size.width))"
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.setContentSize(size)
                    host.frame = CGRect(origin: .zero, size: size)
                    host.rootView = AnyView(
                        ZStack {
                            ContextBackdrop()
                            WorkspaceToolDock(session: session, editing: editing)
                            if mode == "Selection" { WorkspaceSelectionActions(session: session, editing: editing) }
                        }.workspaceToolLayout(in: session).font(Appearance.body).foregroundStyle(Appearance.ink)
                            .preferredColorScheme(dark ? .dark : .light).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle())
                            .hoverHints())
                    session.toolControlsShown = true
                    for _ in 0..<4 { await waitForLayout(host) }
                    let context = try XCTUnwrap(session.sceneOverlayFrames[mode == "Selection" ? "overlay.selection-actions.panel" : "overlay.context"], name)
                    XCTAssertTrue(host.bounds.contains(context), "\(name): \(context)")
                    if mode != "Selection" {
                        let row = try XCTUnwrap(session.sceneOverlayFrames["overlay.tools"], name)
                        XCTAssertGreaterThan(context.minY, row.maxY, name)
                    }
                    XCTAssertNil(session.sceneOverlayFrames["overlay.actions"], name)
                    if session.dataEditor != nil || session.toolWorkspace != nil || mode == "Selection" {
                        if mode != "Selection", session.dataEditor == nil, session.toolWorkspace == nil {
                            XCTAssertFalse(
                                descendants(host).compactMap { $0 as? HoverHintTarget }.contains { $0.accessibilityHelp()?.hasPrefix("Close ") == true })
                        } else {
                            let close = try target("Close ", in: host)
                            let closeFrame = close.convert(close.bounds, to: host)
                            XCTAssertEqual(closeFrame.minY, context.minY + 8, accuracy: 1, name)
                        }
                    } else {
                        XCTAssertFalse(descendants(host).compactMap { $0 as? HoverHintTarget }.contains { $0.accessibilityHelp()?.hasPrefix("Close ") == true })
                    }
                    if ["Paint", "Stamp", "Paste", "Erase", "Terrain", "Level"].contains(mode) {
                        for prefix in ["Zoom out", "Zoom in", "Frame selection"] {
                            XCTAssertFalse(
                                descendants(host).compactMap { $0 as? HoverHintTarget }.contains { $0.accessibilityHelp()?.hasPrefix(prefix) == true },
                                name + ": " + prefix)
                        }
                    }
                    let backdrop = try XCTUnwrap(descendants(host).compactMap { $0 as? ContextBackdropView }.first)
                    backdrop.color = .systemGreen
                    let first = try sample(host, rect: context)
                    let outside = CGRect(x: size.width - 8, y: size.height - 8, width: 4, height: 4)
                    let outsideBefore = try sample(host, rect: outside)
                    backdrop.color = .systemPink
                    await waitForLayout(host)
                    XCTAssertEqual(try sample(host, rect: context), first, name + ": scene must not show through the panel")
                    XCTAssertNotEqual(try sample(host, rect: outside), outsideBefore, name + ": backdrop probe must change")
                    let padding = CGPoint(x: context.minX + 3, y: context.minY + 3)
                    XCTAssertFalse(host.hitTest(host.convert(padding, to: host.superview)) === backdrop, name + ": panel padding must consume input")
                    let gap = CGPoint(x: 4, y: 120)
                    XCTAssertTrue(host.hitTest(host.convert(gap, to: host.superview)) === backdrop, name + ": exposed scene must receive input")
                    if mode == "Erase" {
                        for title in ["Brush size", "Erase blocks", "Erase entities", "Erase dropped items", "Brush shape"] {
                            let control = try target(title, in: host)
                            XCTAssertTrue(context.insetBy(dx: 7, dy: 7).contains(control.convert(control.bounds, to: host)), name + ": " + title)
                        }
                        XCTAssertLessThan(context.height, 140, name)
                    }
                    if mode == "Terrain" || mode == "Level" {
                        let operation = try target("Terrain operation", in: host)
                        let footprint = try target("Brush footprint", in: host)
                        XCTAssertTrue(context.insetBy(dx: 7, dy: 7).contains(operation.convert(operation.bounds, to: host)), name)
                        XCTAssertTrue(context.insetBy(dx: 7, dy: 7).contains(footprint.convert(footprint.bounds, to: host)), name)
                        XCTAssertLessThan(context.width, Appearance.panelWidth, name)
                        XCTAssertLessThan(context.height, 304, name)

                    }
                    if mode == "Stamp" || mode == "Paste" {
                        let catalog = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"], name)
                        XCTAssertTrue(context.contains(catalog), name)
                        XCTAssertGreaterThan(catalog.height, 64, name)
                        XCTAssertFalse(
                            descendants(host).compactMap { $0 as? HoverHintTarget }.contains {
                                $0.accessibilityHelp()?.hasPrefix("Finish duplication") == true
                            }, name)
                    }
                    try snapshot(host, name: name)
                }
            }
        }
        let finalRevision = await editing.document.revision
        XCTAssertEqual(finalRevision, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private func target(_ prefix: String, in host: NSView) throws -> HoverHintTarget {
        try XCTUnwrap(
            descendants(host).compactMap { $0 as? HoverHintTarget }.first { $0.accessibilityHelp()?.hasPrefix(prefix) == true }, "Missing control: " + prefix)
    }

    private func sample(_ view: NSView, rect: CGRect) throws -> [[Int]] {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: rect))
        view.cacheDisplay(in: rect, to: bitmap)
        let inset = min(Int(CGFloat(bitmap.pixelsWide) / rect.width * 4), bitmap.pixelsWide / 2, bitmap.pixelsHigh / 2)
        return try [
            (inset, inset), (bitmap.pixelsWide - 1 - inset, inset),
            (inset, bitmap.pixelsHigh / 2), (bitmap.pixelsWide - 1 - inset, bitmap.pixelsHigh / 2),
            (inset, bitmap.pixelsHigh - 1 - inset), (bitmap.pixelsWide - 1 - inset, bitmap.pixelsHigh - 1 - inset),
        ].map { x, y in
            let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
            return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent].map { Int(($0 * 255).rounded()) }
        }
    }

    private func snapshot(_ host: NSView, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent(name + "-\(scale)x.png"))
        }
    }
}

private struct ContextBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> ContextBackdropView { ContextBackdropView() }
    func updateNSView(_ view: ContextBackdropView, context: Context) {}
}

private final class ContextBackdropView: NSView {
    var color = NSColor.systemGreen { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.fill()
    }
}
