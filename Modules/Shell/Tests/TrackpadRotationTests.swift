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
    func testContextReadFailureUsesTheActionErrorAndCannotOverwriteANewerSelection() async throws {
        for changesTarget in [false, true] {
            let entered = expectation(description: "Rotation neighbor read held")
            let gate = RotationContextReadGate(entered)
            defer { Task { await gate.release() } }
            let point = BlockPosition(x: 15, y: 8, z: 8)
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[point.index] = 1
            let column = ChunkColumn(
                address: point.column, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices)],
                sourceBytes: 0, fingerprint: 0)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/rotation-read-" + UUID().uuidString)) { address in
                if address == ColumnAddress(x: 1, z: 0) {
                    await gate.wait()
                    throw WorldError.invalid("Controlled rotation context read failure")
                }
                return address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
            }
            let editing = EditingSession(document: document) { _ in }
            editing.exportMaterials = ScenarioFixture.materials
            editing.select(BlockSelection(point, point))
            editing.rotationAxes = [.y]
            let gesture = TrackpadRotationSession()
            let camera = CameraSnapshot(position: SIMD3(15, 12, 1), forward: SIMD3(0, -0.5, 1), aspect: 1, inputAt: nil)
            XCTAssertTrue(gesture.update(20, camera: camera, in: editing))
            await fulfillment(of: [entered], timeout: 5)
            if changesTarget {
                editing.select(BlockSelection(.init(x: 3, y: 8, z: 8), .init(x: 3, y: 8, z: 8)))
                editing.statusModel.message = "New selection remains current"
            }
            await gate.release()
            await gesture.waitForPreview()
            XCTAssertNil(gesture.preview)
            if changesTarget {
                XCTAssertEqual(editing.statusModel.message, "New selection remains current")
            } else {
                XCTAssertTrue(editing.statusModel.message.contains("Rotation preview"))
                XCTAssertTrue(editing.statusModel.message.contains("Controlled rotation context read failure"))
            }
            _ = gesture.cancel()
            let history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
            await editing.finish()
        }
    }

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
        var redraws = 0
        gesture.aligned = { detents += 1 }
        gesture.invalidated = { redraws += 1 }
        let revision = await editing.document.revision
        XCTAssertTrue(gesture.update(20, camera: camera, in: editing))
        XCTAssertEqual(redraws, 1)
        await gesture.waitForPreview()
        let buffer = try XCTUnwrap(fixture.session.renderer?.resolvePreview(gesture.preview)?.geometry?.buffer)
        XCTAssertEqual(redraws, 2)
        XCTAssertTrue(gesture.update(0, camera: camera, in: editing))
        XCTAssertEqual(redraws, 2)
        for _ in 0..<100 { XCTAssertTrue(gesture.update(0.7, camera: camera, in: editing)) }
        XCTAssertEqual(redraws, 102)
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

    func testTrackpadKeepsRepeatedPreviewAndUsesWorldStepOnRelease() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let value = BlockClipboard(
            dataVersion: 3955, size: .init(2, 1, 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0, 0], objects: [])
        let origin = BlockPosition(x: 5, y: 2, z: 4)
        let step = SIMD3(4, 0, 0)
        let plan = PlacementPlan(clipboard: value, origin: origin, repeatCount: 2, step: step)
        editing.setApplyImmediately(false)
        editing.replacePreview(.placement(plan), accepting: nil)
        await editing.previewWork.wait()
        editing.rotationAxes = [.y]
        let preview = try XCTUnwrap(editing.presentedPreview?.render)
        let revision = await editing.document.revision
        let gesture = TrackpadRotationSession()
        let camera = CameraSnapshot(position: SIMD3(12, 20, -15), forward: SIMD3(0, -0.5, 1), aspect: 1, inputAt: nil)
        XCTAssertTrue(gesture.update(90, camera: camera, counterclockwise: 1, in: editing))
        await gesture.waitForPreview()
        XCTAssertNil(gesture.preview)
        XCTAssertNil(gesture.rotation(in: editing))
        XCTAssertEqual(editing.presentedPreview?.render?.identity, preview.identity)
        XCTAssertEqual(editing.preview?.placement?.extent, plan.extent)
        gesture.finish(in: editing)
        await gesture.waitUntilIdle()
        let turned = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(turned.clipboard.size, .init(1, 1, 2))
        XCTAssertEqual(turned.repeatCount, 2)
        XCTAssertEqual(turned.step, step)
        let beforeApply = await editing.document.revision
        XCTAssertEqual(beforeApply, revision)
        editing.apply()
        await editing.waitForAction()
        let status = await editing.document.status()
        XCTAssertTrue(status.canUndo)
        XCTAssertEqual(status.revision, revision + 1)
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
        var redraws = 0
        gesture.invalidated = { redraws += 1 }
        gesture.motionEnabled = false
        XCTAssertTrue(gesture.update(100, camera: camera, in: editing))
        await gesture.waitForPreview()
        XCTAssertNil(gesture.preview)
        XCTAssertNil(gesture.rotation(in: editing))
        XCTAssertTrue(gesture.update(10, camera: camera, in: editing))
        XCTAssertEqual(redraws, 1)
        XCTAssertTrue(gesture.cancel())
        XCTAssertEqual(redraws, 2)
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

private actor RotationContextReadGate {
    private let entered: XCTestExpectation
    private var released = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    init(_ entered: XCTestExpectation) { self.entered = entered }
    func wait() async {
        guard !released else { return }
        if waiting.isEmpty { entered.fulfill() }
        await withCheckedContinuation { waiting.append($0) }
    }
    func release() {
        released = true
        let pending = waiting
        waiting.removeAll()
        for continuation in pending { continuation.resume() }
    }
}
