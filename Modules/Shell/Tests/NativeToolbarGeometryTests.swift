import AppKit
import Concurrency
import Editing
import Formats
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class NativeToolbarGeometryTests: XCTestCase {
    func testSaveAndApplyModeKeepTheirPositionsWithinTheNativeGroupWhenAcceptanceAndProgressChange() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 320), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Color.clear)
        let controller = WorkspaceWindowToolbar(session: session)
        controller.attach(to: window)
        defer {
            controller.detach()
            window.contentView = nil
            window.close()
        }
        let frame = try XCTUnwrap(window.contentView?.superview)
        var before: [CGRect]?
        for state in 0..<4 {
            editing.setApplyImmediately(state % 2 == 1)
            editing.statusModel.saveProgress = state >= 2 ? LoadingProgress(name: "Save", step: LoadingStep(title: "Writing", completed: 1, total: 2)) : nil
            editing.statusModel.saveNotice = state == 3 ? "Retry saving" : nil
            controller.refresh()
            await waitForLayout(frame)
            let hints = controller.toolbar.items.compactMap(\.view).flatMap(targets)
            let save = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Save structure") == true })
            let mode = try XCTUnwrap(
                hints.first { $0.accessibilityHelp()?.hasPrefix(editing.brushModel.applyImmediately ? "Apply immediately\n" : "Preview\n") == true })
            let group = try XCTUnwrap(controller.toolbar.items.first { $0.itemIdentifier.rawValue == "editing" }?.view)
            let rectangles = [mode, save].map { $0.convert($0.bounds, to: group) }
            if let before { XCTAssertEqual(rectangles, before) } else { before = rectangles }
            XCTAssertTrue([mode, save].allSatisfy { $0.visibleRect.height >= Appearance.controlHeight - 0.5 })
        }
        editing.statusModel.saveProgress = nil
        editing.statusModel.saveNotice = nil
        await session.shutdown()
    }

    func testDocumentHeadersKeepFullCellsOnOneBaselineInAllSaveStates() async throws {
        var records: [[String: Any]] = []
        for kind in ["structure", "world", "nether", "isolate"] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            try prepare(kind, in: fixture)
            if kind == "world" || kind == "nether" {
                fixture.session.open(
                    fixture.root.appendingPathComponent(kind == "nether" ? "world/DIM-1" : "world"),
                    preparedMaterials: fixture.session.editing?.exportMaterials)
                await fixture.session.waitForOpening()
            } else if kind == "isolate" {
                fixture.session.editing?.select(.init(.zero, .zero))
                fixture.session.isolateSelection()
                await fixture.session.workshop.waitUntilReady()
            }
            let session = kind == "isolate" ? try XCTUnwrap(fixture.session.workshop.activeEditor) : fixture.session
            let editing = try XCTUnwrap(session.editing)
            if kind == "nether" { XCTAssertTrue(session.sceneDimension.contains("nether")) }
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 1440, height: 320), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.title = session.title
            let host = NSHostingView(rootView: Color.clear)
            window.contentView = host
            let controller = WorkspaceWindowToolbar(session: session)
            controller.attach(to: window)
            defer {
                controller.detach()
                window.contentView = nil
                window.close()
            }
            let frame = try XCTUnwrap(window.contentView?.superview)
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: appearance)
                for width in [1040.0, 1440] {
                    window.setContentSize(CGSize(width: width, height: 320))
                    for immediate in [true, false] {
                        editing.setApplyImmediately(immediate)
                        for saving in [false, true] {
                            editing.statusModel.saveProgress =
                                saving ? LoadingProgress(name: "Save", step: LoadingStep(title: "Writing chunks", completed: 50, total: 100)) : nil
                            controller.refresh()
                            await waitForLayout(frame)
                            records.append(try inspect(window, scene: host, kind: kind, width: width, immediate: immediate, saving: saving))
                            if kind == "world", width == 1440, !immediate, !saving { try capture(frame, appearance: appearance) }
                        }
                    }
                }
            }
            editing.statusModel.saveProgress = nil
            await fixture.session.shutdown()
        }
        XCTAssertEqual(records.count, 64)
        if let directory = captureDirectory {
            try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys]).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("geometry.json"))
        }
    }

    private func prepare(_ kind: String, in fixture: EditorFeedbackFixture) throws {
        guard kind == "world" || kind == "nether" else { return }
        let world = fixture.root.appendingPathComponent("world")
        let prepared = try makeTestWorld()
        try FileManager.default.moveItem(at: prepared, to: world)
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let nether = world.appendingPathComponent("DIM-1/region")
        try FileManager.default.createDirectory(at: nether, withIntermediateDirectories: true)
        for file in try FileManager.default.contentsOfDirectory(at: world.appendingPathComponent("region"), includingPropertiesForKeys: nil) {
            try FileManager.default.copyItem(at: file, to: nether.appendingPathComponent(file.lastPathComponent))
        }
    }

    private func inspect(_ window: NSWindow, scene: NSView, kind: String, width: Double, immediate: Bool, saving: Bool) throws -> [String: Any] {
        let toolbar = try XCTUnwrap(window.toolbar)
        XCTAssertEqual(window.toolbarStyle, .unifiedCompact)
        XCTAssertEqual(window.titlebarAccessoryViewControllers.count, 1)
        let frame = try XCTUnwrap(window.contentView?.superview)
        let roots = toolbar.items.compactMap(\.view) + window.titlebarAccessoryViewControllers.map(\.view)
        let hints = roots.flatMap(targets)
        XCTAssertTrue(hints.contains { $0.accessibilityHelp()?.hasPrefix("Isolate\n") == true })
        XCTAssertTrue(hints.contains { $0.accessibilityHelp()?.hasPrefix(kind == "world" || kind == "nether" ? "Save world" : "Save structure") == true })
        XCTAssertTrue(toolbar.items.allSatisfy { $0.menuFormRepresentation != nil })
        let visible = hints.filter { $0.window === window && !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty }
        XCTAssertFalse(visible.isEmpty)
        let sceneRect = scene.convert(scene.bounds, to: frame)
        var cells: [[String: Any]] = []
        for target in visible {
            let rect = target.convert(target.bounds, to: frame)
            XCTAssertEqual(target.bounds.height, Appearance.controlHeight, accuracy: 0.5, target.accessibilityHelp() ?? "")
            XCTAssertEqual(target.visibleRect.height, target.bounds.height, accuracy: 0.5, target.accessibilityHelp() ?? "")
            XCTAssertFalse(rect.intersects(sceneRect), target.accessibilityHelp() ?? "")
            cells.append(["title": target.accessibilityHelp() ?? "", "x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height])
        }
        let centers = visible.map { $0.convert($0.bounds, to: frame).midY }
        XCTAssertLessThanOrEqual((centers.max() ?? 0) - (centers.min() ?? 0), 1)
        return [
            "kind": kind, "width": width, "immediate": immediate, "saving": saving, "appearance": window.effectiveAppearance.name.rawValue,
            "backing_scale": window.backingScaleFactor, "cells": cells, "visible_items": toolbar.visibleItems?.count ?? 0,
        ]
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }

    private var captureDirectory: String? {
        ProcessInfo.processInfo.environment["STRUCTURA_TOOLBAR_CAPTURE"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_STRUCTURA_TOOLBAR_CAPTURE"]
    }

    private func capture(_ view: NSView, appearance: NSAppearance.Name) throws {
        guard let directory = captureDirectory else { return }
        let rect = NSRect(x: view.bounds.minX, y: view.bounds.maxY - 64, width: view.bounds.width, height: 64)
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(rect.width) * scale, pixelsHigh: Int(rect.height) * scale,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = rect.size
            view.cacheDisplay(in: rect, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("header-\(appearance.rawValue)-\(scale)x.png"))
        }
    }
}
