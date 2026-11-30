import AppKit
import DataUI
import Editing
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class CompactPaintContextTests: XCTestCase {
    private var frames: [String: CGRect] = [:]

    func testCatalogKeepsItsStartWhenContentChangesWithoutOpeningSelectionOrNumericFields() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(original)
        await editing.waitForSelection()
        editing.choosePointerTool(.paint, keepingSelection: true)
        XCTAssertTrue(session.paintCatalogShown)
        XCTAssertEqual(editing.selectedEntity?.data, original.data)
        let size = CGSize(width: 1040, height: 650)
        let host = NSHostingView(
            rootView: WorkspaceSceneControls(session: session, editing: editing)
                .font(Appearance.body).buttonStyle(PixelButtonStyle()).hoverHints()
                .onWorkspaceToolFramesChange { self.frames = $0 })
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        defer {
            window.contentView = nil
            window.close()
        }
        await settle(host, session: session)
        let initial = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
        XCTAssertEqual(initial.minY, try XCTUnwrap(session.sceneOverlayFrames["overlay.context"]).minY, accuracy: 0.5)
        let initialSearch = try searchFrame(in: host)
        XCTAssertGreaterThan(initial.height, 100)
        XCTAssertNil(session.sceneOverlayFrames["overlay.selection.model"])
        let choices: [(ScenePaletteTab, String, String, String)] = [
            (.blocks, "minecraft:stone", "Stone", "stone"), (.items, "minecraft:experience_bottle", "Experience Bottle", "bottle"),
            (.entities, "minecraft:pig", "Pig", "pig"), (.effects, "minecraft:lightning_bolt", "Lightning Bolt", "lightning"),
        ]
        for (tab, identifier, name, query) in choices {
            session.choosePaletteTab(tab)
            let browser = try XCTUnwrap(session.paletteBrowsers[tab])
            browser.search = query
            session.choosePalette(identifier, kind: tab.kind)
            await session.palettePlacement.wait()
            await settle(host, session: session)
            if tab == .blocks {
                XCTAssertFalse(editing.isStamping)
                XCTAssertEqual(editing.materialModel.blockIdentifier, identifier)
            } else {
                XCTAssertTrue(editing.isStamping)
                XCTAssertEqual(editing.placementName, name)
            }
            let catalog = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
            XCTAssertEqual(catalog.minY, initial.minY, accuracy: 0.5, name)
            XCTAssertEqual(catalog.minX, initial.minX, accuracy: 0.5)
            XCTAssertEqual(catalog.width, initial.width, accuracy: 0.5)
            XCTAssertEqual(catalog.height, initial.height, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(catalog.height, 232)
            XCTAssertEqual(try searchFrame(in: host).minY, initialSearch.minY, accuracy: 0.5, name)
            XCTAssertEqual(try searchFrame(in: host).minX, initialSearch.minX, accuracy: 0.5, name)
            XCTAssertNil(session.sceneOverlayFrames["overlay.selection.model"])
            let hints = hints(host)
            XCTAssertNotNil(hints.first { $0.accessibilityHelp()?.hasPrefix((tab == .blocks ? "Paint material" : name) + "\n") == true })
            for prefix in ["Placement destination", "Copy spacing", "Current paste options", "Follow cursor"]
                + (tab == .blocks ? [] : ["Place blocks", "Place entities"])
            {
                XCTAssertFalse(hints.contains { $0.accessibilityHelp()?.hasPrefix(prefix) == true }, prefix)
            }
            XCTAssertFalse(hints.contains { $0.accessibilityHelp()?.hasPrefix("Paste options\n") == true })
            try capture(host, name: tab.rawValue)
        }
        let blocks = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air], indices: [0, 0], objects: [])
        try session.placeCopy(blocks, blocks: true, creatures: true)
        await settle(host, session: session)
        let catalog = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
        XCTAssertEqual(catalog.minY, initial.minY, accuracy: 0.5)
        XCTAssertEqual(catalog.minX, initial.minX, accuracy: 0.5)
        XCTAssertEqual(catalog.width, initial.width, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(catalog.height, 232)
        XCTAssertEqual(try searchFrame(in: host).minY, initialSearch.minY, accuracy: 0.5)
        let options = try XCTUnwrap(hints(host).first { $0.accessibilityHelp()?.hasPrefix("Paste options\n") == true })
        XCTAssertEqual(options.bounds.size, CGSize(width: 28, height: 28))
        XCTAssertNil(session.sceneOverlayFrames["overlay.selection.model"])
        for (tab, _, name, query) in choices.reversed() {
            session.choosePaletteTab(tab)
            await settle(host, session: session)
            XCTAssertEqual(session.paletteBrowsers[tab]?.search, query, name)
            XCTAssertEqual(try searchFrame(in: host).minY, initialSearch.minY, accuracy: 0.5, name)
        }
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testShapeSettingsAndConditionsChangeOnlyTheSpaceBelowTheCatalog() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        let size = CGSize(width: 1040, height: 480)
        let host = NSHostingView(
            rootView: WorkspaceSceneControls(session: session, editing: editing)
                .font(Appearance.body).buttonStyle(PixelButtonStyle()).hoverHints()
                .onWorkspaceToolFramesChange { self.frames = $0 })
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        defer {
            window.contentView = nil
            window.close()
        }
        await settle(host, session: session)
        let browser = try XCTUnwrap(session.paletteBrowsers[.blocks])
        browser.turnPage(1)
        await settle(host, session: session)
        let offset = try XCTUnwrap(browser.content).offset
        let first = try XCTUnwrap(browser.content?.choices.first?.identifier)
        XCTAssertGreaterThan(offset, 0)
        let initial = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
        let initialSearch = try searchFrame(in: host)
        let initialSize = try controlFrame("Brush size", in: host)
        let initialShape = try controlFrame("Brush shape", in: host)
        for shape in BrushShape.allCases {
            editing.brushModel.brushShape = shape
            await settle(host, session: session)
            let catalog = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
            XCTAssertEqual(catalog.minY, initial.minY, accuracy: 0.5, shape.rawValue)
            XCTAssertEqual(catalog.minX, initial.minX, accuracy: 0.5, shape.rawValue)
            XCTAssertEqual(catalog.height, initial.height, accuracy: 0.5, shape.rawValue)
            XCTAssertEqual(try searchFrame(in: host).minY, initialSearch.minY, accuracy: 0.5, shape.rawValue)
            XCTAssertEqual(try controlFrame("Brush size", in: host).minY, initialSize.minY, accuracy: 0.5, shape.rawValue)
            XCTAssertEqual(try controlFrame("Brush shape", in: host).minY, initialShape.minY, accuracy: 0.5, shape.rawValue)
            XCTAssertEqual(browser.content?.offset, offset, shape.rawValue)
            XCTAssertEqual(browser.content?.choices.first?.identifier, first, shape.rawValue)
            let choices = try XCTUnwrap(browser.content).choices
            let cards = hints(host).filter { target in
                choices.contains { target.accessibilityHelp()?.hasPrefix($0.name + "\n" + $0.detail) == true }
            }
            let bottom = try XCTUnwrap(cards.map { $0.convert($0.bounds, to: host).maxY }.max())
            XCTAssertEqual(catalog.maxY - bottom, Appearance.panelPadding, accuracy: 0.5, shape.rawValue)
            let panel = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
            let axes = [.cylinder, .disk, .square].contains(shape) ? ["Brush axis"] : []
            for title in ["Brush size", "Brush shape"] + axes + (shape == .cylinder ? ["Brush height"] : []) {
                let target = try XCTUnwrap(hints(host).first { $0.accessibilityHelp()?.hasPrefix(title) == true }, title)
                let rect = target.convert(target.bounds, to: host)
                XCTAssertTrue(panel.insetBy(dx: -0.5, dy: -0.5).contains(rect), "\(shape.rawValue): \(title): \(rect) outside \(panel)")
                XCTAssertGreaterThanOrEqual(rect.minY, catalog.maxY - 0.5, title)
            }
            if shape == .cylinder { try capture(host, name: "cylinder") }
        }
        editing.brushModel.brushShape = .cylinder
        editing.materialModel.filterExpression = "minecraft:air"
        session.inspectorBrushSettingsShown = true
        await settle(host, session: session)
        let catalog = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
        XCTAssertEqual(catalog.minY, initial.minY, accuracy: 0.5)
        XCTAssertEqual(try searchFrame(in: host).minY, initialSearch.minY, accuracy: 0.5)
        XCTAssertEqual(try controlFrame("Brush size", in: host).minY, initialSize.minY, accuracy: 0.5)
        XCTAssertEqual(try controlFrame("Brush shape", in: host).minY, initialShape.minY, accuracy: 0.5)
        XCTAssertEqual(browser.content?.offset, offset)
        XCTAssertEqual(browser.content?.choices.first?.identifier, first)
        XCTAssertGreaterThan(catalog.height, Appearance.controlHeight * 2)
        XCTAssertTrue(hints(host).contains { $0.accessibilityHelp() == "Paint destination condition\nOnly Air" })
        XCTAssertNotNil(hints(host).first { $0.accessibilityHelp()?.hasPrefix("Clear Paint conditions\n") == true })
        XCTAssertNotNil(hints(host).first { $0.accessibilityHelp()?.hasPrefix("Paint material\n") == true })
        let panel = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
        XCTAssertTrue(panel.insetBy(dx: -0.5, dy: -0.5).contains(try controlFrame("Brush height", in: host)))
        try capture(host, name: "conditions")
        let larger = CGSize(width: 1600, height: 1000)
        window.setContentSize(larger)
        host.frame = CGRect(origin: .zero, size: larger)
        await settle(host, session: session)
        XCTAssertGreaterThan(try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"]).height, catalog.height)
        XCTAssertEqual(browser.content?.offset, offset)
        XCTAssertEqual(browser.content?.choices.first?.identifier, first)
        XCTAssertNil(session.sceneOverlayFrames["overlay.selection.model"])
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    private func searchFrame(in host: NSView) throws -> CGRect {
        try controlFrame("Search resources\n", in: host)
    }

    private func controlFrame(_ prefix: String, in host: NSView) throws -> CGRect {
        let target = try XCTUnwrap(hints(host).first { $0.accessibilityHelp()?.hasPrefix(prefix) == true }, prefix)
        return target.convert(target.bounds, to: host)
    }

    private func capture(_ host: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let rect = try XCTUnwrap(frames["overlay.context"] ?? frames["layout.context"])
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
        host.cacheDisplay(in: rect, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("paint-" + name + ".png"))
    }

    private func settle(_ host: NSView, session: DocumentSession) async {
        await waitForLayout(
            host,
            until: { _ in
                guard let panel = self.frames["overlay.context"] ?? self.frames["layout.context"],
                    let catalog = session.sceneOverlayFrames["overlay.context.catalog"]
                else { return false }
                return abs(panel.minY - 8) < 0.5 && panel.insetBy(dx: -0.5, dy: -0.5).contains(catalog)
                    && session.paletteBrowsers[session.paletteTab]?.isCurrent == true
            })
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints)
    }
}
