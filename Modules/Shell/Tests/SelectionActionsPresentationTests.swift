import Document
import Editing
import Foundation
import Meshing
import PixelUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SelectionActionsPresentationTests: XCTestCase {
    func testActionAnchorWaitsForPublishedPlacementAndCancelRejectsTheLateTarget() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        do {
            let editing = try XCTUnwrap(session.editing)
            let document = editing.document
            let source = BlockSelection(.init(x: 2, y: 0, z: 1), .init(x: 4, y: 0, z: 3))
            let size = CGSize(width: 1000, height: 750)
            let file = try Data(contentsOf: fixture.file)
            let before = await document.snapshot()
            session.choosePointerTool(.select)
            session.setApplyImmediately(false)
            session.camera.position = SIMD3(14, 16, 32)
            session.camera.yaw = 180
            session.camera.pitch = 30
            editing.select(source)
            await editing.waitForSelection()
            let captured = try await document.copy(SelectionRequest(selection: source), id: UUID())
            let value = captured.value
            let target = try XCTUnwrap(session.selectionActionsTarget)
            session.toggleSelectionActions()
            let menu = try XCTUnwrap(session.currentSelectionActions)
            var shown = source
            var rectangle = try projection(source, in: session, size: size)
            XCTAssertEqual(session.selectionActionsProjection(size: size), rectangle)
            for x in [8, 12, 16] {
                let began = expectation(description: "Action anchor preparation at \(x) held")
                let release = DispatchSemaphore(value: 0)
                defer { release.signal() }
                let pool = editing.previewPool
                let blocking = Task {
                    try await pool.run {
                        began.fulfill()
                        release.wait()
                    }
                }
                await fulfillment(of: [began], timeout: 5)
                let oldRender = editing.presentedPreview?.render?.identity
                let plan = PlacementPlan(
                    clipboard: value, origin: .init(x: x, y: 0, z: 1), source: captured, repeatCount: 2, step: SIMD3(4, 0, 0))
                let requested = try projection(plan.extent, in: session, size: size)
                XCTAssertNotEqual(requested, rectangle)
                editing.replacePreview(.placement(plan), accepting: nil)
                let pending = editing.previewWork.task
                let deadline = Date(timeIntervalSinceNow: 5)
                while pool.outstanding < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(1)) }
                XCTAssertGreaterThanOrEqual(pool.outstanding, 2)
                XCTAssertEqual(editing.preview?.extent, plan.extent)
                XCTAssertEqual(editing.presentedPreview?.proposal.extent ?? editing.selection, shown)
                XCTAssertEqual(editing.presentedPreview?.render?.identity, oldRender)
                XCTAssertEqual(session.selectionActionsProjection(size: size), rectangle)
                XCTAssertEqual(session.selectionActionsTarget, target)
                XCTAssertEqual(session.currentSelectionActions?.id, menu.id)
                XCTAssertEqual(session.currentSelectionActions?.origin, menu.origin)
                if x == 16 {
                    editing.cancel()
                    shown = source
                    rectangle = try projection(source, in: session, size: size)
                    XCTAssertEqual(session.selectionActionsProjection(size: size), rectangle)
                }
                release.signal()
                try await blocking.value
                await pending?.value
                await editing.previewWork.wait()
                if x == 16 {
                    XCTAssertNil(editing.preview)
                    XCTAssertNil(editing.presentedPreview)
                } else {
                    shown = plan.extent
                    rectangle = requested
                    XCTAssertEqual(editing.presentedPreview?.proposal.extent, shown)
                    XCTAssertNotNil(editing.presentedPreview?.render)
                    XCTAssertNotEqual(editing.presentedPreview?.render?.identity, oldRender)
                }
                XCTAssertEqual(session.selectionActionsProjection(size: size), rectangle)
                XCTAssertEqual(editing.selection, source)
                XCTAssertEqual(session.selectionActionsTarget, target)
                XCTAssertEqual(session.currentSelectionActions?.id, menu.id)
                XCTAssertEqual(session.currentSelectionActions?.origin, menu.origin)
            }
            let after = await document.snapshot()
            let history = await document.history()
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            XCTAssertEqual(after.revision, before.revision)
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: fixture.file), file)
        } catch {
            await session.shutdown()
            throw error
        }
        await session.shutdown()
    }

    private func projection(_ selection: BlockSelection, in session: DocumentSession, size: CGSize) throws -> CGRect {
        let presented = session.cameraPresentation
        let camera = CameraSnapshot(position: presented.position, forward: presented.forward, aspect: Float(size.width / size.height), inputAt: nil)
        return try XCTUnwrap(
            SceneTargetLabelLayout.project(
                OutlineBox(lower: selection.lower.vector, upper: selection.upper.vector + SIMD3(repeating: 1)), camera: camera, size: size))
    }
}
