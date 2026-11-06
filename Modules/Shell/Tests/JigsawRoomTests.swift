import AppKit
import CoreText
import Document
import Editing
import Jigsaw
import JigsawCore
import Maps
import Meshing
import PixelUI
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class JigsawRoomTests: XCTestCase {
    func testPartSceneContainsTheProjectGeometryAndKeepsItsFrameOnReturn() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workspace = root.application.jigsaw
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        root.editJigsawPart("demo:start")
        await root.application.jigsawCommandTask?.value
        let child = try XCTUnwrap(root.workshop.activeEditor)
        XCTAssertEqual(workspace.selectedPart, "demo:start")
        _ = try await waitForTerrain(XCTUnwrap(child.coordinator))
        let texture = try SceneCapture.texture(in: child)
        let camera = CameraSnapshot(position: SIMD3(14, 10, -14), forward: SIMD3(-0.48, -0.32, 0.82), aspect: 1.6, inputAt: nil)
        var frame = MetalViewport(session: child).sceneFrame(texture: texture, camera: camera)
        frame.time = 0
        frame.view.animatedTextures = false
        frame.view.savedLighting = false
        frame.view.dayTime = nil
        frame.selection = nil
        frame.guides = nil
        let before = try await SceneCapture.pixels(frame, in: child)
        let colors = Set(stride(from: 0, to: before.count, by: 4).map { i in UInt32(before[i]) | UInt32(before[i + 1]) << 8 | UInt32(before[i + 2]) << 16 })
        XCTAssertGreaterThan(colors.count, 8)
        child.showWorld()
        root.showJigsaw()
        XCTAssertTrue(root.workshop.activeEditor === child)
        let after = try await SceneCapture.pixels(frame, in: child)
        XCTAssertEqual(after, before)
        await root.shutdown()
    }

    func testEmptyRoomCommandsAndStaleMenusCannotUndoOrEditTheSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        let menus = ApplicationMenu(session: fixture.session)
        let point = BlockPosition.zero
        source.perform { document, id in try await document.fill(.init(point, point), with: .init(name: "minecraft:gold_block", properties: [:]), id: id) }
        await source.waitForAction()
        let revision = source.documentRevision
        let edit = try XCTUnwrap(menus.root.item(withTitle: "Edit")?.submenu)
        menus.refresh(edit)
        let oldUndo = try XCTUnwrap(edit.items.first { $0.title.hasPrefix("Undo") })
        let oldAction = try XCTUnwrap(oldUndo.action)
        let workspace = root.application.jigsaw
        try workspace.create(id: "demo:main")
        root.showJigsaw()
        XCTAssertFalse(try XCTUnwrap(oldUndo.target as? NSMenuItemValidation).validateMenuItem(oldUndo))
        _ = oldUndo.target?.perform(oldAction, with: oldUndo)
        XCTAssertFalse(EditorCommand.undo.enabled(in: root))
        XCTAssertFalse(EditorCommand.delete.enabled(in: root))
        EditorCommand.undo.perform(in: root)
        await source.waitForAction()
        XCTAssertEqual(source.documentRevision, revision)
        var project = try XCTUnwrap(workspace.project)
        project.generation.depth = 2
        workspace.update(project, label: "Depth")
        EditorCommand.undo.perform(in: root)
        XCTAssertEqual(workspace.project?.generation.depth, 6)
        XCTAssertEqual(source.documentRevision, revision)
        menus.refresh(edit)
        XCTAssertFalse(edit.items.contains { $0.title == "Paste" || $0.title == "Move selection…" })
        let file = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        menus.refresh(file)
        XCTAssertNotNil(file.item(withTitle: "Open jigsaw project…"))
        XCTAssertNil(file.item(withTitle: "Export structure…"))
        await root.shutdown()
    }

    func testJigsawKeepsWorldStructureAndIsolateIndependentAcrossTwentyReturns() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        let workshop = root.workshop
        let bytes = try Data(contentsOf: fixture.file)
        try await workshop.create(fixture.value, to: fixture.root.appendingPathComponent("Unsaved.nbt"), newStructure: true)
        let structure = try XCTUnwrap(workshop.activeEditor)
        let structureEditing = try XCTUnwrap(structure.editing)
        structureEditing.select(.init(.zero, .init(x: 2, y: 2, z: 2)))
        structure.isolateSelection()
        await workshop.waitUntilReady()
        let isolated = try XCTUnwrap(workshop.activeEditor)
        let isolatedEditing = try XCTUnwrap(isolated.editing)
        let sourceRevision = source.documentRevision
        let isolatedRevision = isolatedEditing.documentRevision
        let workspace = root.application.jigsaw
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        isolated.showJigsaw()
        XCTAssertTrue(workshop.isJigsawRoom)
        XCTAssertNil(workshop.activeEditor)
        XCTAssertTrue(workshop.jigsawReturnDocument === isolated)
        root.editJigsawPart("demo:start")
        await root.application.jigsawCommandTask?.value
        let part = try XCTUnwrap(workshop.activeEditor)
        let editing = try XCTUnwrap(part.editing)
        XCTAssertTrue(root.jigsawDocument === part)
        XCTAssertEqual(workshop.documents.count, 3)
        XCTAssertFalse(editing.document === source.document)
        XCTAssertFalse(editing.document === isolatedEditing.document)
        XCTAssertFalse(editing.document === structureEditing.document)
        XCTAssertNil(part.inheritedEnvironment)
        let point = BlockPosition(x: 3, y: 0, z: 3)
        editing.perform { document, id in try await document.fill(.init(point, point), with: .init(name: "minecraft:emerald_block", properties: [:]), id: id) }
        await editing.waitForAction()
        part.camera.position = SIMD3(18, 12, 17)
        let camera = AsyncTestCheckpoint(part.cameraPresentation)
        let revision = editing.documentRevision
        workspace.graphCamera.orbit(SIMD2(30, -20))
        workspace.graphOffsets["part:demo:start"] = SIMD3(5, 0, 3)
        let graphCamera = workspace.graphCamera
        for _ in 0..<20 {
            part.showWorld()
            XCTAssertTrue(workshop.activeEditor === isolated)
            isolated.showJigsaw()
            XCTAssertTrue(workshop.activeEditor === part)
            XCTAssertEqual(part.cameraPresentation, camera.value)
            XCTAssertEqual(editing.documentRevision, revision)
            XCTAssertEqual(workspace.graphCamera, graphCamera)
            XCTAssertEqual(workspace.graphOffsets["part:demo:start"], SIMD3(5, 0, 3))
        }
        XCTAssertEqual(source.documentRevision, sourceRevision)
        XCTAssertEqual(isolatedEditing.documentRevision, isolatedRevision)
        XCTAssertTrue(structureEditing.isNewStructure)
        XCTAssertFalse(structure.closing)
        XCTAssertFalse(isolated.closing)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        part.chooseJigsawTool(.paint)
        XCTAssertTrue(workshop.activeEditor === part)
        XCTAssertTrue(part.canBrushScene)
        part.escapeWorkspace()
        XCTAssertTrue(workshop.activeEditor === isolated)
        isolated.showJigsaw()
        part.choosePointerTool(.select)
        XCTAssertTrue(workshop.activeEditor === part)
        XCTAssertTrue(workspace.shown)
        await root.shutdown()
    }

    func testGraphConnectorAndWeightedLinkNavigateToTheirExactEditorsAndSaveTogether() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workspace = root.application.jigsaw
        let bytes = try Data(contentsOf: fixture.file)
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        root.showJigsaw()
        workspace.refreshGraph()
        await workspace.waitForGraph()
        let graph = try XCTUnwrap(workspace.graph)
        let connector = try XCTUnwrap(graph.edges.first { $0.part == "demo:start" && $0.point != nil })
        root.activateJigsawGraphItem(connector.id)
        await root.application.jigsawCommandTask?.value
        await workspace.waitUntilIdle()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        XCTAssertEqual(child.jigsawPartID, "demo:start")
        XCTAssertEqual(editing.cornerA, connector.point)
        XCTAssertEqual(workspace.connectorInput?.point, connector.point)
        XCTAssertEqual(workspace.graphSelection, connector.id)
        XCTAssertFalse(workspace.connectionMatches.isEmpty)
        XCTAssertFalse(workspace.hasPendingInput)
        let link = try XCTUnwrap(graph.edges.first { $0.part == "demo:hall" && $0.element != nil })
        child.activateJigsawGraphItem(link.id)
        XCTAssertEqual(workspace.selectedPool, "demo:rooms")
        XCTAssertEqual(workspace.selectedElement, link.element)
        XCTAssertEqual(workspace.section, .pools)
        var project = try XCTUnwrap(workspace.project)
        let pool = try XCTUnwrap(project.pools.firstIndex { $0.id == link.pool })
        let element = try XCTUnwrap(project.pools[pool].elements.firstIndex { $0.id == link.element })
        project.pools[pool].elements[element].weight = 7
        workspace.update(project, label: "Weight")
        workspace.refreshGraph()
        await workspace.waitForGraph()
        XCTAssertEqual(workspace.graph?.edges.first { $0.id == link.id }?.label, "7 ×")
        workspace.undo()
        XCTAssertEqual(workspace.project?.pools[pool].elements[element].weight, 3)
        workspace.redo()
        XCTAssertEqual(workspace.project?.pools[pool].elements[element].weight, 7)
        let file = fixture.root.appendingPathComponent("Pack.structurajigsaw")
        workspace.save(to: file)
        await workspace.waitUntilIdle()
        try await root.saveJigsawProjectNow()
        let reopened = try JigsawProjectFiles.read(file).0
        XCTAssertEqual(reopened.pools[pool].elements[element].weight, 7)
        _ = try JigsawProjectFiles.export(reopened, to: fixture.root.appendingPathComponent("pack"))
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertFalse(editing.hasUnsavedChanges)
        await root.shutdown()
    }

    func testEmptyProjectShowsNoSourceViewportAndPartRoomStartsNoWorldMaps() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.showJigsaw()
        let host = NSHostingView(rootView: WorkshopContainer(session: root).frame(width: 1040, height: 480))
        host.frame = CGRect(x: 0, y: 0, width: 1040, height: 480)
        await settle(host)
        XCTAssertFalse(descendants(host).contains { $0 is MetalViewport || $0 is MapScrollInput.Control })
        root.application.jigsaw.createExample(id: "demo:main")
        await root.application.jigsaw.waitUntilIdle()
        root.editJigsawPart("demo:start")
        await root.application.jigsawCommandTask?.value
        let child = try XCTUnwrap(root.workshop.activeEditor)
        await settle(host)
        XCTAssertTrue(descendants(host).contains { ($0 as? MetalViewport)?.session === child })
        child.toggleMap()
        child.openMap(.north)
        child.showWorkspace(.map(.top))
        child.updateMap(force: true)
        await child.maps.waitUntilIdle()
        XCTAssertFalse(child.maps.shown)
        let data = try await child.maps.diagnostics()
        let diagnostics = try JSONDecoder().decode(MapDiagnostics.self, from: data)
        XCTAssertEqual(diagnostics.retainedSources, 0)
        XCTAssertEqual(diagnostics.volumeDecodes, 0)
        XCTAssertTrue(child.showsScene)
        await root.shutdown()
    }

    func testJigsawGraphAndRoomFitNarrowAndWideWindowsAtBothRasterScales() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workspace = root.application.jigsaw
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        root.showJigsaw()
        workspace.refreshGraph()
        await workspace.waitForGraph()
        if let font = PixelUI.bundle.url(forResource: "Monocraft", withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
        for opened in [false, true] {
            if opened {
                root.editJigsawPart("demo:start")
                await root.application.jigsawCommandTask?.value
            }
            for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
                let host = NSHostingView(rootView: WorkshopContainer(session: root).frame(width: size.width, height: size.height))
                host.appearance = NSAppearance(named: .aqua)
                host.frame = CGRect(origin: .zero, size: size)
                await settle(host)
                let hints = descendants(host).compactMap { $0 as? HoverHintTarget }
                for prefix in ["Fit graph\n", "Zoom graph in\n", "Focus neighbours\n", "Save jigsaw project"] {
                    let targets = hints.filter { $0.accessibilityHelp()?.hasPrefix(prefix) == true }
                    XCTAssertFalse(targets.isEmpty, prefix)
                    for target in targets {
                        let frame = target.convert(target.bounds, to: host)
                        XCTAssertTrue(host.bounds.contains(frame), prefix)
                        if !opened, !prefix.hasPrefix("Save") {
                            for (name, overlay) in root.sceneOverlayFrames {
                                XCTAssertFalse(frame.intersects(overlay), "\(prefix) is covered by \(name) at \(size)")
                            }
                        }
                    }
                }
                for scale in [1, 2] {
                    let bitmap = try XCTUnwrap(
                        NSBitmapImageRep(
                            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                    bitmap.size = size
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let folder =
                        try ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"].map { URL(fileURLWithPath: $0) }
                        ?? TestResources.repositoryURL("build/dev/evidence/ui28-14/screenshots")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: folder.appendingPathComponent("jigsaw-\(opened ? "room" : "graph")-\(Int(size.width))-\(scale)x.png"))
                }
            }
        }
        await root.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ host: NSView) async {
        for _ in 0..<5 {
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
