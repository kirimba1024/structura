import Document
import Editing
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class TrackpadRotationTests: XCTestCase {
    func testContinuousRotationReusesOnePreviewAndReleaseMakesOneUndoableQuarterTurn() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(BlockSelection(.zero, .init(x: 7, y: 3, z: 7)))
        await editing.waitForSelection()
        await editing.rotationWork.wait()
        editing.setApplyImmediately(true)
        let gesture = TrackpadRotationSession()
        let camera = CameraSnapshot(position: SIMD3(12, 20, -15), forward: simd_normalize(SIMD3<Float>(-8, -16, 19)), aspect: 1.5, inputAt: nil)
        var detents = 0
        gesture.aligned = { detents += 1 }
        let revision = await editing.document.revision
        XCTAssertTrue(gesture.update(20, camera: camera, in: editing))
        await gesture.waitForPreview()
        let buffer = try XCTUnwrap(fixture.session.renderer?.resolvePreview(gesture.preview)?.geometry?.buffer)
        for _ in 0..<100 { XCTAssertTrue(gesture.update(0.7, camera: camera, in: editing)) }
        XCTAssertEqual(gesture.degrees, -90, accuracy: 1e-8)
        XCTAssertTrue(fixture.session.renderer?.resolvePreview(gesture.preview)?.geometry?.buffer === buffer)
        XCTAssertNil(editing.preview)
        let beforeRelease = await editing.document.revision
        XCTAssertEqual(beforeRelease, revision)
        XCTAssertEqual(detents, 1)
        gesture.finish(in: editing)
        await gesture.waitUntilIdle()
        let status = await editing.document.status()
        XCTAssertEqual(status.revision, revision + 1)
        XCTAssertTrue(status.canUndo)
        XCTAssertFalse(gesture.active)
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.status()
        XCTAssertFalse(undone.canUndo)
        XCTAssertTrue(undone.canRedo)
        await fixture.session.shutdown()
    }

    func testCancelAndReduceMotionLeaveTheDocumentAndPreviousPreviewIntact() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(BlockSelection(.zero, .init(x: 7, y: 3, z: 7)))
        await editing.waitForSelection()
        await editing.rotationWork.wait()
        let gesture = TrackpadRotationSession()
        let camera = CameraSnapshot(position: SIMD3(12, 20, -15), forward: simd_normalize(SIMD3<Float>(-8, -16, 19)), aspect: 1.5, inputAt: nil)
        gesture.motionEnabled = false
        XCTAssertTrue(gesture.update(100, camera: camera, in: editing))
        await gesture.waitForPreview()
        XCTAssertNil(gesture.preview)
        XCTAssertNil(gesture.rotation(in: editing))
        XCTAssertTrue(gesture.cancel())
        gesture.finish(in: editing)
        XCTAssertNil(editing.preview)
        let status = await editing.document.status()
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(status.isDirty)
        gesture.motionEnabled = true
        XCTAssertTrue(gesture.update(90, camera: camera, in: editing))
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        XCTAssertNil(gesture.rotation(in: editing))
        gesture.finish(in: editing)
        await gesture.waitForPreview()
        XCTAssertNil(editing.preview)
        XCTAssertFalse(gesture.active)
        await fixture.session.shutdown()
    }
}
