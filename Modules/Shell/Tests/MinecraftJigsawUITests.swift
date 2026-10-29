import AppKit
import CoreText
import Editing
import Formats
import JigsawCore
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class MinecraftJigsawUITests: XCTestCase {
    func testBrowserHasRealChoicesAndReadableUnavailableStateAtBothRasterScales() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session, workspace = root.application.jigsaw
        root.application.chosenClient = client
        root.showMinecraftJigsawExamples()
        let bytes = try Data(contentsOf: fixture.file)
        if let font = PixelUI.bundle.url(forResource: "Monocraft", withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
        let view = host(root, size: CGSize(width: 900, height: 540))
        for size in [CGSize(width: 900, height: 540), CGSize(width: 1440, height: 900)] {
            view.frame = CGRect(origin: .zero, size: size)
            await settle(view)
            await workspace.waitForMinecraftExamples()
            await settle(view)
            XCTAssertEqual(workspace.minecraftExamples.count, 10)
            XCTAssertTrue(workspace.minecraftExamplesError.isEmpty)
            XCTAssertNil(workspace.project)
            XCTAssertNil(root.application.jigsawCommandTask)
            let hints = descendants(view).compactMap { $0 as? HoverHintTarget }
            XCTAssertTrue(hints.contains { $0.accessibilityHelp()?.hasPrefix("Ancient city\n") == true })
            let back = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Back to project\n") == true })
            XCTAssertTrue(view.bounds.contains(back.convert(back.bounds, to: view)))
            for scale in [1, 2] { try save(view, name: "minecraft-examples-\(Int(size.width))-\(scale)x", scale: scale) }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        workspace.stopBrowsingMinecraftExamples()
        XCTAssertNil(workspace.project)
        await root.shutdown()
    }

    func testCopyFromAnExistingPartOpensTheNativeStartWithoutWritingTheSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let dialogs = WindowDialogs { _, complete in complete(.alertSecondButtonReturn) }
        let root = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", fixture.root.appendingPathComponent("copy-logs").path]), dialogs: dialogs)
        root.application.chosenClient = client
        root.open(fixture.file, preparedMaterials: try TestResources.java1211Materials())
        await root.waitForOpening()
        let source = try XCTUnwrap(root.editing)
        let bytes = try Data(contentsOf: fixture.file), revision = source.documentRevision, history = source.statusModel.history
        let camera = cameraValues(root)
        let workspace = root.application.jigsaw
        workspace.createExample(id: "old:main")
        await workspace.waitUntilIdle()
        root.editJigsawPart("old:start")
        await root.application.jigsawCommandTask?.value
        let oldChild = try XCTUnwrap(root.workshop.editor)
        let oldFile = try XCTUnwrap(oldChild.editing?.structure?.file)
        oldChild.showMinecraftJigsawExamples()
        workspace.newProjectName = "My village"
        let entries = try await Task.detached { [client] in try JigsawMinecraftExamples.catalog(client) }.value
        let entry = try XCTUnwrap(entries.first { $0.id == "minecraft:village_plains" })
        oldChild.importMinecraftJigsawExample(entry)
        await root.application.jigsawCommandTask?.value
        let current = try XCTUnwrap(root.workshop.editor)
        XCTAssertFalse(current === oldChild)
        XCTAssertTrue(oldChild.closing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))
        XCTAssertEqual(workspace.project?.title, "My village")
        XCTAssertEqual(current.jigsawPartID, workspace.project?.extras["minecraft_start_part"]?.text)
        XCTAssertTrue(workspace.isDirty)
        XCTAssertFalse(workspace.graphExpanded)
        XCTAssertTrue(root.workshop.isJigsawRoom)
        XCTAssertEqual(root.editing?.documentRevision, revision)
        XCTAssertEqual(source.statusModel.history, history)
        XCTAssertEqual(cameraValues(root), camera)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertEqual(workspace.project?.generation.naturalPlacement, false)
        await root.shutdown()
    }

    func testLeavingDuringCopyDoesNotReplaceTheProjectOrStealTheRoom() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session, workspace = root.application.jigsaw
        root.application.chosenClient = client
        let entries = try await Task.detached { [client] in try JigsawMinecraftExamples.catalog(client) }.value
        let entry = try XCTUnwrap(entries.first { $0.id == "minecraft:village_plains" })
        let bytes = try Data(contentsOf: fixture.file)
        root.showMinecraftJigsawExamples()
        workspace.newProjectName = "Late village"
        root.importMinecraftJigsawExample(entry)
        await Task.yield()
        root.workshop.returnToDocument()
        workspace.stopBrowsingMinecraftExamples()
        await root.application.jigsawCommandTask?.value
        XCTAssertNil(workspace.project)
        XCTAssertFalse(root.workshop.isJigsawRoom)
        XCTAssertFalse(root.application.jigsawCommandBusy)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }

    private var client: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar") }

    private func host(_ session: DocumentSession, size: CGSize) -> NSHostingView<some View> {
        let view = NSHostingView(rootView: JigsawRoomView(session: session).hoverHints().frame(maxWidth: .infinity, maxHeight: .infinity))
        view.appearance = NSAppearance(named: .aqua); view.frame = CGRect(origin: .zero, size: size)
        return view
    }

    private func settle(_ view: NSView) async {
        for _ in 0..<5 { await Task.yield(); view.layoutSubtreeIfNeeded(); view.displayIfNeeded(); try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private func cameraValues(_ session: DocumentSession) -> [Double] {
        [session.camera.position.x, session.camera.position.y, session.camera.position.z, Double(session.camera.yaw), Double(session.camera.pitch)]
    }

    private func save(_ view: NSView, name: String, scale: Int) throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = view.bounds.size; view.cacheDisplay(in: view.bounds, to: bitmap)
        let output = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Structura-minecraft-examples")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: output.appendingPathComponent(name + ".png"))
    }
}
