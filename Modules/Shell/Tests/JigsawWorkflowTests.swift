import AppKit
import CoreText
import Document
import Editing
import Formats
import Jigsaw
import JigsawCore
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class JigsawWorkflowTests: XCTestCase {
    func testCaptureConnectorUndoSaveAndExportNeverModifyTheSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let parent = try XCTUnwrap(root.editing)
        let workspace = root.application.jigsaw
        let original = try Data(contentsOf: fixture.file)
        try workspace.create(id: "demo:main")
        let selection = BlockSelection(BlockPosition(x: 4, y: 0, z: 4), BlockPosition(x: 6, y: 2, z: 6))
        parent.select(selection)
        root.captureJigsawSelection(id: "demo:room")
        await parent.waitForAction()
        await root.application.jigsawCommandTask?.value
        let child = try XCTUnwrap(root.workshop.activeEditor, workspace.error)
        let editing = try XCTUnwrap(child.editing)
        XCTAssertTrue(child.editsJigsawPart)
        XCTAssertEqual(workspace.project?.parts.first?.dimensions, [3, 3, 3])
        XCTAssertNotEqual(editing.structure?.file, fixture.file)
        let point = BlockPosition.zero
        let connector = JigsawConnector(point: point, orientation: "south_up", name: "demo:door", target: "demo:door")
        let baseline = await editing.document.revision
        editing.setApplyImmediately(true)
        child.applyJigsawConnector(connector, baseline: baseline)
        await editing.waitForAction()
        let changed = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(changed.value.palette[0].name, "minecraft:jigsaw")
        XCTAssertEqual(changed.value.objects.first?.data["name"]?.text, "demo:door")
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(undone.value.palette[0].name, "minecraft:stone")
        editing.redo()
        await editing.waitForAction()
        var project = try XCTUnwrap(workspace.project)
        project.pools = [JigsawPool(id: "demo:start", elements: [JigsawPoolElement(template: "demo:room")])]
        project.generation.startPool = "demo:start"
        workspace.update(project, label: "Configure start")
        let projectFile = fixture.root.appendingPathComponent("Project.structurajigsaw")
        workspace.save(to: projectFile)
        await workspace.waitUntilIdle()
        try await child.saveJigsawProjectNow()
        let reopened = try JigsawProjectFiles.read(projectFile).0
        XCTAssertEqual(reopened.parts[0].connectors.first?.name, "demo:door")
        let loaded = try StructureFormat.load(reopened.parts[0].template, text: false)
        let saved = try StructureFormat.read(loaded.root, blocks: loaded.blocks)
        XCTAssertEqual(saved.objects.first { $0.position == BlockPosition(x: 1, y: 1, z: 1) }?.data["CustomChest"], .long(99))
        XCTAssertFalse(workspace.isDirty)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertEqual(EditorCommand.save.title(in: child), "Save jigsaw project")
        let export = fixture.root.appendingPathComponent("export")
        _ = try JigsawProjectFiles.export(reopened, to: export)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertFalse(parent.hasUnsavedChanges)
        let workingFile = try XCTUnwrap(editing.structure?.file)
        await root.shutdown()
        XCTAssertFalse(FileManager.default.fileExists(atPath: workingFile.path))
    }

    func testChangingPartsProtectsCurrentEditsAndCleansRejectedWorkingFiles() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workspace = root.application.jigsaw
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        root.editJigsawPart("demo:start")
        await root.application.jigsawCommandTask?.value
        let child = try XCTUnwrap(root.workshop.activeEditor, workspace.error)
        let editing = try XCTUnwrap(child.editing)
        let file = try XCTUnwrap(editing.structure?.file)
        let point = BlockPosition(x: 3, y: 0, z: 3)
        editing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:emerald_block", properties: [:]), id: id)
        }
        await editing.waitForAction()
        root.editJigsawPart("demo:start")
        await root.application.jigsawCommandTask?.value
        XCTAssertTrue(root.workshop.editor === child)
        XCTAssertTrue(editing.hasUnsavedChanges)
        let directory = file.deletingLastPathComponent().deletingLastPathComponent()
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        root.editJigsawPart("demo:end")
        await root.application.jigsawCommandTask?.value
        XCTAssertTrue(root.workshop.editor === child, "No parent window means Cancel; a dirty part must stay active")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)), before)
        XCTAssertTrue(editing.hasUnsavedChanges)
        let connector = JigsawConnector(point: .zero)
        try workspace.readConnector(connector, revision: await editing.document.revision, part: "demo:start")
        workspace.connectorInput?.target = "demo:changed"
        let revision = await editing.document.revision
        root.workshop.returnToDocument()
        XCTAssertFalse(root.workshop.active)
        root.showJigsaw()
        XCTAssertTrue(root.workshop.active)
        XCTAssertTrue(root.workshop.editor === child)
        XCTAssertTrue(root.workshop.activeEditor === child)
        XCTAssertTrue(child.editing === editing)
        XCTAssertEqual(workspace.connectorInput?.target, "demo:changed")
        XCTAssertTrue(editing.hasUnsavedChanges)
        let resumedRevision = await editing.document.revision
        XCTAssertEqual(resumedRevision, revision)
        let closed = await child.confirmClose()
        XCTAssertFalse(closed)
        XCTAssertTrue(workspace.hasPendingInput)
        XCTAssertTrue(root.application.pendingChanges.contains { if case .jigsaw = $0 { true } else { false } })
        workspace.discardConnectorInput()
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        root.exit.quit(save: false)
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        await root.shutdown()
    }

    func testJigsawPanelsAndConnectorArrowsRenderOffscreenAtInspectorWidth() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workspace = root.application.jigsaw
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        root.editJigsawPart("demo:start")
        await root.application.jigsawCommandTask?.value
        let child = try XCTUnwrap(root.workshop.activeEditor, workspace.error)
        let editing = try XCTUnwrap(child.editing)
        let part = try XCTUnwrap(workspace.project?.parts.first { $0.id == "demo:start" })
        try workspace.readConnector(XCTUnwrap(part.connectors.first), revision: await editing.document.revision, part: part.id)
        if let font = PixelUI.bundle.url(forResource: "Monocraft", withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
        for section in JigsawSection.allCases {
            workspace.section = section
            if section == .processors {
                workspace.editProcessor("demo:weathering", creating: true)
                await workspace.waitUntilIdle()
            }
            let host = NSHostingView(
                rootView: JigsawPanel(session: child).frame(width: 320, height: 760)
                    .foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle()))
            host.frame = CGRect(x: 0, y: 0, width: 320, height: 760)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            XCTAssertGreaterThanOrEqual(bitmap.pixelsWide, 320)
            XCTAssertEqual(bitmap.pixelsWide * 760, bitmap.pixelsHigh * 320)
            do {
                let output =
                    try ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"].map { URL(fileURLWithPath: $0) }
                    ?? TestResources.repositoryURL("build/dev/evidence/jigsaw-ui")
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: output.appendingPathComponent("jigsaw-" + section.rawValue.lowercased() + ".png"))
            }
        }
        workspace.section = .parts
        child.camera.position = SIMD3(14, 12, 18)
        child.camera.yaw = 135
        child.camera.pitch = 28
        let host = NSHostingView(rootView: JigsawConnectorOverlay(session: child, editing: editing).frame(width: 640, height: 480))
        host.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        XCTAssertNotNil(bitmap.representation(using: .png, properties: [:]))
        await root.shutdown()
    }

    func testReplacingAProjectClosesItsPartAndFailedReplacementKeepsIt() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let dialogs = WindowDialogs { _, complete in complete(.alertSecondButtonReturn) }
        let root = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--logs", fixture.root.appendingPathComponent("replacement-logs").path]), dialogs: dialogs)
        root.open(fixture.file, preparedMaterials: try TestResources.materials())
        await root.waitForOpening()
        let workspace = root.application.jigsaw
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        root.editJigsawPart("demo:start")
        await root.application.jigsawCommandTask?.value
        let child = try XCTUnwrap(root.workshop.editor)
        let file = try XCTUnwrap(child.editing?.structure?.file)
        root.newJigsawProject(id: "Invalid:ID")
        await root.application.jigsawCommandTask?.value
        XCTAssertTrue(root.workshop.editor === child)
        XCTAssertEqual(workspace.project?.id, "demo:main")
        root.newJigsawProject(id: "next:main")
        await root.application.jigsawCommandTask?.value
        XCTAssertEqual(workspace.project?.id, "next:main")
        XCTAssertNil(root.workshop.editor)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(workspace.shown)
        await root.shutdown()
    }
}
