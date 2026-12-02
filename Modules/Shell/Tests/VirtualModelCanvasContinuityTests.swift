import Analysis
import AppKit
import Foundation
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest

@testable import Editing
@testable import Shell

@MainActor final class VirtualModelCanvasContinuityTests: XCTestCase {
    func testMovingTheSamePreparedPasteKeepsTheCanvasFrameAndDoesNotScheduleAnotherUpload() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        do {
            let editing = try XCTUnwrap(session.editing)
            if let coordinator = session.coordinator { await coordinator.finish(flushCache: false) }
            editing.choosePointerTool(.select)
            editing.setApplyImmediately(false)
            editing.select(BlockSelection(.init(x: 2, y: 0, z: 2), .init(x: 3, y: 0, z: 2)))
            await editing.waitForSelection()
            editing.copy()
            await editing.waitForAction()
            editing.paste(followCursor: false)
            editing.movePreview(to: .init(x: 4, y: 1, z: 2))
            await editing.previewWork.wait()
            let projections = editing.projections
            projections.shown = true
            await projections.waitUntilIdle()
            XCTAssertNil(projections.failure)
            let initial = try XCTUnwrap(projections.model, editing.previewDetail)
            XCTAssertGreaterThan(initial.faces, 0)
            let revision = projections.modelRevision
            projections.orbit.drag(dx: 18, dy: 9)
            projections.orbit.zoom(20)
            projections.rotationPaused = true
            let orbit = projections.orbit
            let canvas = SelectionModelCanvas(session: session, presentation: projections.presentation)
            canvas.frame = CGRect(x: 0, y: 0, width: 160, height: 160)
            canvas.reduceMotion = true
            canvas.layoutSubtreeIfNeeded()
            let texture = try SceneCapture.texture(in: session, width: 64, height: 64)
            canvas.render(texture: texture, at: 1)
            let first = try XCTUnwrap(canvas.rendering)
            await first.task.value
            XCTAssertNil(canvas.rendering)
            let renderer = try XCTUnwrap(session.renderer)
            let fence = try SceneCapture.texture(in: session, width: 4, height: 4)
            let frame = DrawableFrame(texture: fence, camera: CameraSnapshot(position: .zero, forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil))
            try await SceneCapture.draw(frame, using: renderer)
            let expected = SceneCapture.pixels(texture)
            XCTAssertGreaterThan(Set(expected).count, 2)
            for origin in [BlockPosition(x: 6, y: 1, z: 2), .init(x: 8, y: 1, z: 2), .init(x: 9, y: 1, z: 2)] {
                editing.movePreview(to: origin)
                XCTAssertNotNil(projections.model)
                XCTAssertEqual(projections.modelRevision, revision)
                canvas.render(texture: texture, at: 1)
                XCTAssertNil(canvas.rendering, "Preparing a new pose retired the canvas handle")
                await editing.previewWork.wait()
                await projections.waitUntilIdle()
                XCTAssertNil(projections.failure)
                XCTAssertEqual(projections.modelRevision, revision)
                XCTAssertEqual(projections.requestedBounds?.lower, origin)
                XCTAssertEqual(projections.orbit, orbit)
                let model = try XCTUnwrap(projections.model)
                XCTAssertEqual(model.opaque.withUnsafeBufferPointer { $0.baseAddress }, initial.opaque.withUnsafeBufferPointer { $0.baseAddress })
                canvas.render(texture: texture, at: 1)
                XCTAssertNil(canvas.rendering, "The same local model scheduled another GPU preparation")
                XCTAssertEqual(SceneCapture.pixels(texture), expected)
            }

            projections.orbit.zoom(20)
            canvas.render(texture: texture, at: 1)
            let oldFrame = try XCTUnwrap(canvas.rendering)
            canvas.transparentBackground = true
            await oldFrame.task.value
            canvas.render(texture: texture, at: 1)
            let replacement = try XCTUnwrap(canvas.rendering)
            await replacement.task.value
            try await SceneCapture.draw(frame, using: renderer)
            XCTAssertEqual(SceneCapture.pixels(texture)[3], 0)
            canvas.render(texture: texture, at: 1)
            XCTAssertNil(canvas.rendering)

            editing.cancel()
            await editing.previewWork.wait()
            XCTAssertEqual(editing.documentRevision, 0)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertFalse(editing.statusModel.isDirty)
        } catch {
            await session.shutdown()
            throw error
        }
        await session.shutdown()
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
    }

}
