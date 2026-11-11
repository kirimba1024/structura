import AppKit
import JigsawCore
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class JigsawStartTests: XCTestCase {
    func testStartOpensAWholeExampleWithoutNamingOrAddingParts() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let bytes = try Data(contentsOf: fixture.file)
        root.showJigsaw()
        let view = host(root, size: CGSize(width: 1040, height: 650))
        await waitForLayout(view)
        _ = try button("Open Jigsaw…", in: view)
        _ = try button("Explore a ready example", in: view)
        XCTAssertFalse(descendants(view).contains { ($0 as? NSTextField)?.isEditable == true })
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        XCTAssertTrue(root.workshop.activeEditor?.isJigsawAssembly == true, root.application.jigsaw.error)
        XCTAssertEqual(root.application.jigsaw.project?.parts.count, 5)
        XCTAssertEqual(root.application.jigsaw.project?.assembly?.instances.count, 5)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }

    func testSingleFileActionsRemainVisibleAtSmallAndLargeWindowSizes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.showJigsaw()
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            let view = host(root, size: size)
            await waitForLayout(view)
            let open = try button("Open Jigsaw…", in: view)
            let example = try button("Explore a ready example", in: view)
            let back = try button(root.returnDocumentTitle, in: view)
            XCTAssertFalse(open.intersects(example))
            XCTAssertFalse(back.intersects(open))
            XCTAssertFalse(descendants(view).contains { ($0 as? NSTextField)?.isEditable == true })
            try snapshot(view, name: "jigsaw-open-\(Int(size.width))")
        }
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
                let targets = descendants(view).compactMap { $0 as? HoverHintTarget }.filter { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true }
                XCTAssertFalse(targets.isEmpty, title)
                for target in targets {
                    let frame = target.convert(target.bounds, to: view)
                    XCTAssertTrue(view.bounds.contains(frame), "\(title): \(frame) in \(view.bounds)")
                    XCTAssertGreaterThanOrEqual(frame.height, 24, title)
                    if title == "New variation" { XCTAssertGreaterThan(frame.width, 80) } else { XCTAssertEqual(frame.width, 28, accuracy: 1, title) }
                }
            }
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

    private func snapshot(_ view: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let directory = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
    }

    private func button(_ title: String, in view: NSView) throws -> CGRect {
        let target = try XCTUnwrap(
            descendants(view).compactMap { $0 as? HoverHintTarget }.first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true }, title)
        let frame = target.convert(target.bounds, to: view)
        XCTAssertTrue(view.bounds.contains(frame), "\(title): \(frame) in \(view.bounds)")
        XCTAssertEqual(frame.width, 28, accuracy: 1)
        XCTAssertGreaterThanOrEqual(frame.height, 28)
        return frame
    }
}
