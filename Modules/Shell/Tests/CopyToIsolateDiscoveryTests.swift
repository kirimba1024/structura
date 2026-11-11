import AppKit
import Editing
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class CopyToIsolateDiscoveryTests: XCTestCase {
    func testCleanupCopyOpensOnlyTheNewIsolateOperationForm() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let source = fixture.session
        let editing = try XCTUnwrap(source.editing)
        let bytes = try Data(contentsOf: fixture.file)
        editing.select(BlockSelection(.zero, .init(x: 7, y: 2, z: 7)))
        await editing.waitForSelection()
        source.openTools(.cleanup)
        await source.workshop.waitUntilReady()
        let child = try XCTUnwrap(source.workshop.activeEditor)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertEqual(child.toolWorkspace, .cleanup)
        XCTAssertTrue(child.showsScene)
        XCTAssertNil(source.toolWorkspace)
        XCTAssertNil(child.editing?.virtualStructure)
        let copy = try XCTUnwrap(child.editing)
        child.openTools(.generation)
        copy.generateStructure(.ground)
        await copy.waitForAction()
        await copy.previewWork.wait()
        XCTAssertTrue(copy.hasGenerationPreview, copy.statusModel.message)
        XCTAssertTrue(copy.canApplyPreview, copy.previewDetail)
        copy.generationModel.profile.depth = 19
        child.closeTools()
        child.openTools(.generation)
        XCTAssertTrue(copy.hasGenerationPreview)
        XCTAssertEqual(copy.generationModel.profile.depth, 19)
        XCTAssertFalse(copy.canApplyPreview)
        child.closeTools()
        copy.cancel()
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await source.shutdown()
    }

    func testSelectHasOneCopyIconWithTheSameIndependentResultAndRefusal() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        editing.select(BlockSelection(.zero, .init(x: 7, y: 2, z: 7)))
        await editing.waitForSelection()
        let history = editing.statusModel.history
        let revision = editing.documentRevision
        let button = SelectionCopyToIsolateButton(session: session)
        XCTAssertNil(button.disabledReason)
        let host = NSHostingView(
            rootView: SelectionActions(editing: editing, session: session, columns: 2).environment(\.pixelOverlayControls, true).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 68, height: 260)
        host.layoutSubtreeIfNeeded()
        let buttons = targets(host).filter { $0.accessibilityHelp()?.hasPrefix("Copy to Isolate\n") == true }
        XCTAssertEqual(buttons.count, 1)
        let target = try XCTUnwrap(buttons.first)
        let frame = target.convert(target.bounds, to: host)
        XCTAssertEqual(frame.width, 28)
        XCTAssertEqual(frame.height, 28)
        XCTAssertTrue(host.bounds.contains(frame))
        button.perform()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertFalse(copy === editing)
        XCTAssertEqual(copy.selection, copy.documentBounds)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        child.showWorld()
        editing.clear()
        await editing.waitForSelection()
        XCTAssertNotNil(button.disabledReason)
        await session.shutdown()
    }
    private func targets(_ view: NSView) -> [HoverHintTarget] { (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets) }
}
