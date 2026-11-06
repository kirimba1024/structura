import AppKit
import CoreText
import Editing
import JigsawCore
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class JigsawStartTests: XCTestCase {
    func testNamedStartCommandsCaptureTheSourceWithoutWritingIt() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workspace = root.application.jigsaw
        let source = try XCTUnwrap(root.editing)
        source.select(.init(.zero, .init(x: 2, y: 0, z: 2)))
        let revision = source.documentRevision
        let bytes = try Data(contentsOf: fixture.file)
        root.showJigsaw()
        workspace.newProjectName = "Мой замок"
        let host = host(root, size: CGSize(width: 1040, height: 650))
        await settle(host)
        try card("Create project", in: host)
        root.newJigsawProject(name: workspace.newProjectName)
        await settle(host)
        await root.application.jigsawCommandTask?.value
        XCTAssertEqual(workspace.project?.title, "Мой замок")
        XCTAssertTrue(workspace.showsStart)
        workspace.newPartName = "Вход в замок"
        await settle(host)
        try card("Use this selection", in: host)
        root.captureNamedJigsawPart()
        await settle(host)
        await source.waitForAction()
        await root.application.jigsawCommandTask?.value
        let project = try XCTUnwrap(workspace.project)
        let part = try XCTUnwrap(project.parts.first)
        XCTAssertEqual(project.name(for: part.id), "Вход в замок")
        XCTAssertEqual(root.workshop.activeEditor?.jigsawPartID, part.id)
        XCTAssertEqual(source.documentRevision, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        let file = fixture.root.appendingPathComponent("Castle.structurajigsaw")
        workspace.save(to: file)
        await workspace.waitUntilIdle()
        XCTAssertTrue(workspace.error.isEmpty)
        let reopened = try JigsawProjectFiles.read(file).0
        XCTAssertEqual(reopened.title, "Мой замок")
        XCTAssertEqual(reopened.name(for: part.id), "Вход в замок")
        XCTAssertEqual(reopened.parts.first?.template, part.template)
        await root.shutdown()
    }

    func testExampleStartCommandOpensARealFiveRoomGraphWithNoResourceIDInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workspace = root.application.jigsaw
        root.showJigsaw()
        workspace.newProjectName = "Rooms to explore"
        let host = host(root, size: CGSize(width: 1040, height: 650))
        await settle(host)
        try card("Try a ready example", in: host)
        root.newJigsawProject(name: workspace.newProjectName, example: true)
        await settle(host)
        await root.application.jigsawCommandTask?.value
        XCTAssertEqual(workspace.project?.title, "Rooms to explore")
        XCTAssertEqual(workspace.project?.parts.count, 5)
        XCTAssertFalse(workspace.showsStart)
        workspace.refreshGraph()
        await workspace.waitForGraph()
        XCTAssertGreaterThan(try XCTUnwrap(workspace.graph).nodes.count, 5)
        await settle(host)
        let project = workspace.identifier
        let panel = try XCTUnwrap(root.sceneOverlayFrames["overlay.context"])
        for title in ["Connection graph", "Focus neighbours", "Fit graph", "Zoom graph out", "Zoom graph in"] {
            let target = try XCTUnwrap(
                descendants(host).compactMap { $0 as? HoverHintTarget }.first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true }, title)
            let frame = target.convert(target.bounds, to: host)
            XCTAssertTrue(host.bounds.contains(frame), title)
            XCTAssertFalse(frame.intersects(panel), title)
            XCTAssertGreaterThanOrEqual(frame.minY, WorkspaceDocumentContext.height, title)
        }
        root.closeToolControls()
        await settle(host)
        XCTAssertNil(root.sceneOverlayFrames["overlay.context"])
        root.showNewJigsawProject()
        await settle(host)
        XCTAssertTrue(workspace.creatingProject)
        try card("Create project", in: host)
        XCTAssertTrue(root.sceneOverlayFrames.isEmpty)
        workspace.creatingProject = false
        await settle(host)
        XCTAssertEqual(workspace.identifier, project)
        XCTAssertFalse(workspace.showsStart)
        XCTAssertNotNil(root.sceneOverlayFrames["overlay.tools"])
        await root.shutdown()
    }

    func testNamedCreationAndFirstStructureCardsFitBothRasterScales() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workspace = root.application.jigsaw
        let editing = try XCTUnwrap(root.editing)
        editing.select(.init(.zero, .init(x: 2, y: 0, z: 2)))
        await editing.waitForSelection()
        root.showJigsaw()
        if let font = PixelUI.bundle.url(forResource: "Monocraft", withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
        for creating in [true, false] {
            if !creating { try workspace.create(name: "My castle") }
            for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
                let host = host(root, size: size)
                await settle(host)
                let labels = Set(descendants(host).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp()?.components(separatedBy: "\n").first })
                XCTAssertTrue(labels.contains(creating ? "Create project" : "Import a template…"))
                XCTAssertFalse(labels.contains("New project ID"))
                XCTAssertFalse(labels.contains("New jigsaw project"), "Start commands belong to the start page")
                for title in creating ? ["Create project", "Try a ready example", "Minecraft examples"] : ["Import a template…", "Use this selection"] {
                    let target = try card(title, in: host)
                    for (name, overlay) in root.sceneOverlayFrames {
                        XCTAssertFalse(target.intersects(overlay), "\(title) is covered by \(name) at \(size)")
                    }
                    XCTAssertGreaterThanOrEqual(target.minY, WorkspaceDocumentContext.height)
                }
                let field = try XCTUnwrap(descendants(host).compactMap { $0 as? NSTextField }.first { $0.isEditable })
                let nameFrame = field.convert(field.bounds, to: host)
                XCTAssertTrue(host.bounds.contains(nameFrame))
                XCTAssertGreaterThanOrEqual(nameFrame.minY, WorkspaceDocumentContext.height)
                await waitForLayout(
                    host,
                    until: { bitmap in
                        let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
                        let text = nameFrame.insetBy(dx: 6, dy: 4)
                        var dark = 0
                        for y in Int(text.minY * scale)..<Int(text.maxY * scale) {
                            for x in Int(text.minX * scale)..<Int(text.maxX * scale) {
                                if let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                                    max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) < 0.5
                                {
                                    dark += 1
                                }
                            }
                        }
                        return dark > 10
                    })
                for scale in [1, 2] {
                    let bitmap = try XCTUnwrap(
                        NSBitmapImageRep(
                            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                    bitmap.size = size
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let folder =
                        try ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"].map { URL(fileURLWithPath: $0) }
                        ?? TestResources.repositoryURL("build/dev/evidence/jigsaw-start")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: folder.appendingPathComponent(
                            "jigsaw-start-\(creating ? "new" : "first")-\(Int(size.width))-\(scale)x.png"))
                }
            }
        }
        await root.shutdown()
    }

    private func host(_ session: DocumentSession, size: CGSize) -> NSHostingView<some View> {
        let host = NSHostingView(rootView: JigsawRoomView(session: session).hoverHints().frame(width: size.width, height: size.height))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(origin: .zero, size: size)
        return host
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    @discardableResult private func card(_ title: String, in host: NSView) throws -> CGRect {
        let target = try XCTUnwrap(
            descendants(host).compactMap { $0 as? HoverHintTarget }.first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true }, title)
        let frame = target.convert(target.bounds, to: host)
        XCTAssertTrue(host.bounds.contains(frame), "\(title): \(frame) in \(host.bounds)")
        XCTAssertGreaterThan(frame.width, 200)
        XCTAssertGreaterThanOrEqual(frame.height, 140)
        return frame
    }

    private func settle(_ host: NSView) async {
        await waitForLayout(host)
    }
}
