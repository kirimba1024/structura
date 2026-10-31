import AppKit
import Editing
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest
@testable import Shell

@MainActor final class CopyToIsolateDiscoveryTests: XCTestCase {
    func testTheSelectedModelHasANamedCopyActionWithTheSameIndependentResultAndRefusal() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),bytes = try Data(contentsOf: fixture.file)
        editing.select(BlockSelection(.zero,.init(x: 7,y: 2,z: 7))); await editing.waitForSelection()
        let history = editing.statusModel.history,revision = editing.documentRevision
        let button = SelectionCopyToIsolateButton(editing: editing,session: session,showsTitle: true)
        XCTAssertNil(button.disabledReason)
        let host = NSHostingView(rootView: WorkspaceSelectionOverlay(session: session,editing: editing,projections: editing.projections,modelSize: CGSize(width: 240,height: 160)).hoverHints())
        host.frame = CGRect(x: 0,y: 0,width: 240,height: 360); host.layoutSubtreeIfNeeded()
        let target = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix("Copy to Isolate\n") == true })
        let frame = target.convert(target.bounds,to: host)
        XCTAssertGreaterThan(frame.width,100); XCTAssertLessThanOrEqual(frame.maxX,240)
        XCTAssertTrue(host.bounds.contains(frame))
        button.perform(); await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        XCTAssertTrue(child.isIsolatedWorkspace); XCTAssertFalse(copy === editing)
        XCTAssertEqual(copy.selection,copy.documentBounds)
        XCTAssertEqual(editing.statusModel.history,history); XCTAssertEqual(editing.documentRevision,revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        child.showWorld()
        editing.clear(); await editing.waitForSelection()
        XCTAssertNotNil(button.disabledReason)
        await session.shutdown()
    }
    private func targets(_ view: NSView) -> [HoverHintTarget] { (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets) }
}
