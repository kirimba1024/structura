import AppKit
import CryptoKit
import JigsawCore
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class JigsawStartTests: XCTestCase {
    func testJigsawStartsInTheSceneAndOpensAnExampleThroughFile() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let bytes = try Data(contentsOf: fixture.file)
        root.showJigsaw()
        try await waitForEmptyScene(in: root)
        let view = host(root, size: CGSize(width: 1040, height: 650))
        await waitForLayout(view, when: { self.emptyViewport(in: view) != nil })
        let viewport = try XCTUnwrap(emptyViewport(in: view))
        XCTAssertNil(viewport.session.editing)
        XCTAssertTrue(viewport.session.canOrbitScene)
        XCTAssertEqual(viewport.session.camera.pitch, 35)
        XCTAssertTrue(hintTargets("Open Jigsaw…", in: view).isEmpty)
        let menus = ApplicationMenu(session: root)
        let file = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        XCTAssertNotNil(file.item(withTitle: "Open Jigsaw…"))
        XCTAssertNotNil(file.item(withTitle: "Minecraft examples…"))
        let openExample = try XCTUnwrap(file.item(withTitle: "Open example layout"))
        XCTAssertTrue(hintTargets("Explore a ready example", in: view).isEmpty)
        XCTAssertFalse(descendants(view).contains { ($0 as? NSTextField)?.isEditable == true })
        file.performActionForItem(at: file.index(of: openExample))
        await root.application.jigsawCommandTask?.value
        XCTAssertTrue(root.workshop.activeEditor?.isJigsawAssembly == true, root.application.jigsaw.error)
        XCTAssertEqual(root.application.jigsaw.project?.parts.count, 5)
        XCTAssertEqual(root.application.jigsaw.project?.assembly?.instances.count, 5)
        let scene = try XCTUnwrap(root.workshop.activeEditor)
        root.jigsawSettingsShown = true
        scene.closeJigsawProject()
        XCTAssertTrue(root.workshop.isJigsawRoom)
        XCTAssertNil(root.application.jigsaw.project)
        try await waitForEmptyScene(in: root)
        await waitForLayout(view, when: { self.emptyViewport(in: view) != nil })
        XCTAssertNotNil(emptyViewport(in: view))
        XCTAssertNil(root.jigsawAssemblyDocument)
        XCTAssertFalse(root.jigsawSettingsShown)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }

    func testEmptyJigsawUsesTheWholeSceneAtSmallAndLargeWindowSizes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let root = fixture.session
        root.showJigsaw()
        try await waitForEmptyScene(in: root)
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            let view = host(root, size: size)
            await waitForLayout(view, when: { self.emptyViewport(in: view) != nil })
            let viewport = try XCTUnwrap(emptyViewport(in: view))
            XCTAssertEqual(viewport.bounds.width, size.width, accuracy: 1)
            XCTAssertEqual(viewport.bounds.height, size.height, accuracy: 1)
            XCTAssertTrue(hintTargets("Open Jigsaw…", in: view).isEmpty)
            XCTAssertFalse(descendants(view).contains { ($0 as? NSTextField)?.isEditable == true })
            try snapshot(view, name: "jigsaw-open-\(Int(size.width))")
        }
        await root.shutdown()
    }

    func testDuplicateChoiceNamesShowBothIdentifiersAndCancelKeepsTheCurrentAssembly() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workspace = root.application.jigsaw
        let project = try JigsawExample.preparedProject(id: "village:house")
        var resources = try project.resources()
        let definition = try XCTUnwrap(resources["data/village/worldgen/structure/house.json"])
        resources["data/fort/worldgen/structure/house.json"] = definition
        resources["data/village/worldgen/structure/tower.json"] = definition
        let bytes = try TestResources.archive(resources.map { ($0.key, $0.value) }).data
        let file = fixture.root.appendingPathComponent("Shared names.zip")
        try bytes.write(to: file)
        let fingerprint = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()

        for id in ["fort:house", "village:house"] {
            root.openJigsawFile(file)
            await root.application.jigsawCommandTask?.value
            XCTAssertEqual(workspace.importChoices, ["fort:house", "village:house", "village:tower"])
            let view = host(root, size: CGSize(width: 1040, height: 480))
            await waitForLayout(view, when: { !self.hintTargets("View Tower", in: view).isEmpty })
            let fort = try button("View House (fort:house)", in: view)
            let village = try button("View House (village:house)", in: view)
            XCTAssertFalse(fort.intersects(village))
            _ = try button("View Tower", in: view)
            root.chooseJigsawStructure(id)
            await root.application.jigsawCommandTask?.value
            XCTAssertEqual(workspace.project?.id, id)
            XCTAssertEqual(workspace.sourceSHA256, fingerprint)
        }

        let accepted = try XCTUnwrap(root.workshop.activeEditor)
        XCTAssertTrue(accepted.isJigsawAssembly)
        let revision = workspace.revision
        root.jigsawSettingsShown = true
        root.openJigsawFile(file)
        await root.application.jigsawCommandTask?.value
        let view = host(root, size: CGSize(width: 1040, height: 480))
        await waitForLayout(view, when: { !self.hintTargets("Cancel", in: view).isEmpty })
        _ = try button("Cancel", in: view)
        accepted.escapeWorkspace()
        XCTAssertTrue(workspace.importChoices.isEmpty)
        XCTAssertTrue(root.jigsawSettingsShown)
        await waitForLayout(view, when: { !self.hintTargets("Repeat seed", in: view).isEmpty })

        root.showMinecraftJigsawExamples()
        await waitForLayout(view, when: { !self.hintTargets("Close Minecraft examples", in: view).isEmpty })
        accepted.escapeWorkspace()
        XCTAssertFalse(workspace.browsingMinecraftExamples)
        XCTAssertTrue(root.jigsawSettingsShown)
        await waitForLayout(view, when: { !self.hintTargets("Repeat seed", in: view).isEmpty })

        XCTAssertEqual(workspace.project?.id, "village:house")
        XCTAssertEqual(workspace.revision, revision)
        XCTAssertEqual(workspace.sourceSHA256, fingerprint)
        XCTAssertTrue(root.workshop.activeEditor === accepted)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await root.shutdown()
    }

    func testViewerCommandsKeepNamedVariationAndCompactViewControlsAtSmallAndLargeSizes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let workspace = root.application.jigsaw
        workspace.selectedInstance = "hall"
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            let view = host(root, size: size)
            await waitForLayout(view)
            XCTAssertFalse(descendants(view).compactMap { $0 as? NSTextField }.contains { ["Edit source", "Save"].contains($0.stringValue) })
            for title in ["New variation", "3D", "Top", "Isometric", "Focus part", "Inspect connection"] {
                let targets = hintTargets(title, in: view)
                XCTAssertFalse(targets.isEmpty, title)
                for target in targets {
                    let frame = target.convert(target.bounds, to: view)
                    XCTAssertTrue(view.bounds.contains(frame), "\(title): \(frame) in \(view.bounds)")
                    XCTAssertGreaterThanOrEqual(frame.height, 24, title)
                    XCTAssertEqual(frame.width, 28, accuracy: 1, title)
                }
            }
            func variations() -> [CGRect] {
                hintTargets("New variation", in: view).map { $0.convert($0.bounds, to: view) }
            }
            let variation = variations()
            XCTAssertEqual(variation.count, 1)
            XCTAssertTrue(hintTargets("Stop", in: view).isEmpty)
            root.application.jigsawCommandBusy = true
            defer { root.application.jigsawCommandBusy = false }
            await waitForLayout(view, when: { !self.hintTargets("Stop", in: view).isEmpty })
            let stop = try button("Stop", in: view)
            let settings = try button("Generator and details", in: view)

            root.jigsawSettingsShown = true
            await waitForLayout(view, when: { !self.hintTargets("Repeat seed", in: view).isEmpty })
            let repeatSeed = try button("Repeat seed", in: view)
            XCTAssertFalse(repeatSeed.intersects(settings))
            XCTAssertFalse(repeatSeed.intersects(stop))
            XCTAssertEqual(variations(), variation)
            XCTAssertEqual(hintTargets("Stop", in: view).count, 1)
            XCTAssertTrue(hintTargets("Stop generation", in: view).isEmpty)
            XCTAssertEqual(try button("Stop", in: view), stop)

            root.escapeWorkspace()
            await waitForLayout(view, when: { self.hintTargets("Repeat seed", in: view).isEmpty })
            XCTAssertFalse(root.jigsawSettingsShown)
            XCTAssertEqual(try button("Generator and details", in: view), settings)
            XCTAssertEqual(try button("Stop", in: view), stop)
            root.application.jigsawCommandBusy = false
            await waitForLayout(view, when: { self.hintTargets("Stop", in: view).isEmpty })
            try snapshot(view, name: "jigsaw-viewer-\(Int(size.width))")
        }
        await root.shutdown()
    }

    private func host(_ session: DocumentSession, size: CGSize) -> NSHostingView<some View> {
        let view = NSHostingView(rootView: JigsawRoomView(session: session).hoverHints().frame(width: size.width, height: size.height))
        view.appearance = NSAppearance(named: .aqua)
        view.frame = CGRect(origin: .zero, size: size)
        return view
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private func emptyViewport(in view: NSView) -> MetalViewport? {
        descendants(view).compactMap { $0 as? MetalViewport }.first { $0.session.isEmptyJigsaw }
    }

    private func waitForEmptyScene(in root: DocumentSession) async throws {
        let scene = try XCTUnwrap(root.jigsawEmptyDocument)
        await scene.waitForOpening()
        _ = try XCTUnwrap(scene.renderer, scene.details)
    }

    private func snapshot(_ view: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let directory = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
    }

    private func hintTargets(_ title: String, in view: NSView) -> [HoverHintTarget] {
        descendants(view).compactMap { $0 as? HoverHintTarget }.filter { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true }
    }

    private func button(_ title: String, in view: NSView) throws -> CGRect {
        let target = try XCTUnwrap(hintTargets(title, in: view).first, title)
        let frame = target.convert(target.bounds, to: view)
        XCTAssertTrue(view.bounds.contains(frame), "\(title): \(frame) in \(view.bounds)")
        XCTAssertEqual(frame.width, 28, accuracy: 1)
        XCTAssertGreaterThanOrEqual(frame.height, 28)
        return frame
    }
}
