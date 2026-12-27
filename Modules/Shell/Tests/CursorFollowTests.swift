import Document
import Editing
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class CursorFollowTests: XCTestCase {
    func testHeldReadPublishesFreshTemporaryPosesAndThenTheExactHeight() async throws {
        let began = expectation(description: "Surface held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try CursorFollowFixture(gate: gate)
        let editing = fixture.editing
        await fixture.warm()
        editing.trackPlacement(fixture.ray(128))
        await fulfillment(of: [began], timeout: 4)
        let allocations = fixture.allocations.snapshot
        for x in 130..<330 {
            editing.trackPlacement(fixture.ray(x))
            XCTAssertEqual(editing.presentedPreview?.proposal.placement?.origin, .init(x: x, y: 1, z: 0))
            XCTAssertTrue(editing.presentedPreview?.awaitingSurface == true)
            XCTAssertNil(editing.presentedPreview?.edit)
        }
        XCTAssertEqual(fixture.allocations.snapshot.count, allocations.count)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await gate.release()
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.origin, .init(x: 329, y: 5, z: 0))
        XCTAssertFalse(editing.presentedPreview?.awaitingSurface ?? true)
        XCTAssertNil(editing.placement.pendingCursor)
        XCTAssertNotNil(editing.presentedPreview?.edit)
        await fixture.finish()
    }

    func testApplyAcceptsTheSameCellOrShowsTheCorrectedPoseForReview() async throws {
        for floor in [0, 4] {
            let began = expectation(description: "Apply surface held")
            let gate = BrushPathReadGate(began)
            defer { Task { await gate.release() } }
            let fixture = try CursorFollowFixture(gate: gate, farFloor: floor)
            let editing = fixture.editing
            await fixture.warm()
            editing.trackPlacement(fixture.ray(128))
            await fulfillment(of: [began], timeout: 4)
            editing.trackPlacement(fixture.ray(145))
            XCTAssertEqual(editing.presentedPreview?.proposal.placement?.origin, .init(x: 145, y: 1, z: 0))
            XCTAssertTrue(EditorCommand.apply.hint(in: editing).contains("Checking surface"))
            EditorCommand.apply.perform(in: editing)
            XCTAssertTrue(editing.placement.confirming)
            editing.trackPlacement(fixture.ray(200))
            let before = await editing.document.history()
            XCTAssertTrue(before.entries.isEmpty)
            await gate.release()
            await editing.placement.waitForTracking()
            await editing.previewWork.wait()
            await editing.waitForAction()
            if floor > 0 {
                let unaccepted = await editing.document.history()
                XCTAssertTrue(unaccepted.entries.isEmpty)
                XCTAssertFalse(editing.placement.followsCursor)
                XCTAssertEqual(editing.presentedPreview?.proposal.placement?.origin, .init(x: 145, y: 5, z: 0))
                XCTAssertTrue(editing.scenePreviewFeedback?.contains("Review and Apply") == true)
                XCTAssertTrue(editing.canApplyPreview)
                EditorCommand.apply.perform(in: editing)
                await editing.waitForAction()
            }
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            let column = try await editing.document.column(.init(x: 9, z: 0))
            XCTAssertEqual(column?.sections[0]?.state(2, floor + 1, 0).name, "minecraft:stone")
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.column(.init(x: 9, z: 0))
            XCTAssertEqual(undone?.sections[0]?.state(2, floor + 1, 0).name, "minecraft:air")
            await fixture.finish()
        }
    }

    func testAnExplicitClickKeepsItsRayDespiteLaterPointerMotion() async throws {
        let began = expectation(description: "Click surface held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try CursorFollowFixture(gate: gate, immediate: true)
        let editing = fixture.editing
        await fixture.warm()
        XCTAssertTrue(editing.brushModel.applyImmediately)
        editing.trackPlacement(fixture.ray(128))
        await fulfillment(of: [began], timeout: 4)
        editing.confirmPlacement(fixture.ray(145))
        editing.trackPlacement(fixture.ray(200))
        await gate.release()
        await editing.placement.waitForTracking()
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 9, z: 0))
        XCTAssertEqual(column?.sections[0]?.state(2, 5, 0).name, "minecraft:stone")
        let untouched = try await editing.document.column(.init(x: 12, z: 0))
        XCTAssertEqual(untouched?.sections[0]?.state(9, 5, 0).name, "minecraft:air")
        await fixture.finish()
    }

    func testUnknownSurfaceNeverAcceptsTheApproximationAndCanBeRetried() async throws {
        let fixture = try CursorFollowFixture(unavailable: [.init(x: 8, z: 0)])
        let editing = fixture.editing
        await fixture.warm()
        editing.trackPlacement(fixture.ray(128))
        await editing.placement.waitForTracking()
        XCTAssertTrue(editing.presentedPreview?.awaitingSurface == true)
        editing.apply()
        await editing.placement.waitForTracking()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNotNil(editing.placement.pendingCursor)
        editing.trackPlacement(fixture.ray(2))
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertFalse(editing.presentedPreview?.awaitingSurface ?? true)
        await fixture.finish()
    }

    func testSameCellRefinementClearsTheTemporaryReceiptState() async throws {
        let fixture = try CursorFollowFixture()
        let editing = fixture.editing
        await fixture.warm()
        editing.trackPlacement(fixture.ray(3))
        XCTAssertTrue(editing.presentedPreview?.awaitingSurface == true)
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.origin, .init(x: 3, y: 1, z: 0))
        XCTAssertFalse(editing.presentedPreview?.awaitingSurface ?? true)
        XCTAssertNotNil(editing.presentedPreview?.edit)
        await fixture.finish()
    }

    func testCancelRejectsAnOldSurfaceAndStartsWithAnEmptyPlane() async throws {
        let began = expectation(description: "Cancelled surface held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try CursorFollowFixture(gate: gate)
        let editing = fixture.editing
        await fixture.warm()
        editing.trackPlacement(fixture.ray(128))
        await fulfillment(of: [began], timeout: 4)
        editing.cancel()
        editing.paste(followCursor: true)
        editing.trackPlacement(fixture.ray(3))
        await editing.placement.waitForTracking()
        await gate.release()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.origin, .init(x: 3, y: 1, z: 0))
        XCTAssertNil(editing.placement.pendingCursor)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.finish()
    }

    func testManualCoordinatesReplaceTheTemporaryTarget() async throws {
        let began = expectation(description: "Manual target surface held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try CursorFollowFixture(gate: gate)
        let editing = fixture.editing
        await fixture.warm()
        editing.trackPlacement(fixture.ray(128))
        await fulfillment(of: [began], timeout: 4)
        editing.setPlacementCoordinate(.x, to: 3)
        XCTAssertFalse(editing.placement.followsCursor)
        XCTAssertNil(editing.placement.pendingCursor)
        await gate.release()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.origin, .init(x: 3, y: 1, z: 0))
        XCTAssertFalse(editing.presentedPreview?.awaitingSurface ?? true)
        await fixture.finish()
    }

    func testTurningOffFollowingChecksTheSurfaceAndOnlyPinsTheExactTarget() async throws {
        let began = expectation(description: "Fixed target read held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try CursorFollowFixture(gate: gate)
        let editing = fixture.editing
        await fixture.warm()
        editing.setApplyImmediately(true)
        editing.trackPlacement(fixture.ray(128))
        await fulfillment(of: [began], timeout: 4)
        editing.setFollowsCursor(false)
        XCTAssertTrue(editing.placement.confirming)
        await gate.release()
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertFalse(editing.placement.followsCursor)
        XCTAssertEqual(editing.preview?.placement?.origin, .init(x: 128, y: 5, z: 0))
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.finish()
    }

    func testTransformRetainsTheUnconfirmedRayAndRejectsTheOldPlane() async throws {
        let began = expectation(description: "Transformed target read held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try CursorFollowFixture(gate: gate)
        let editing = fixture.editing
        await fixture.warm()
        editing.trackPlacement(fixture.ray(128))
        await fulfillment(of: [began], timeout: 4)
        editing.trackPlacement(fixture.ray(145))
        editing.transform(mirror: false)
        await editing.waitForAction()
        XCTAssertNotNil(editing.placement.pendingCursor)
        XCTAssertFalse(editing.placement.isProvisional)
        await gate.release()
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        let origin = try XCTUnwrap(editing.preview?.placement?.origin)
        XCTAssertNotEqual(editing.placementAnchor, editing.clipboardAnchor)
        XCTAssertEqual(origin + SIMD3(editing.placementAnchor.x, editing.placementAnchor.y, editing.placementAnchor.z), .init(x: 145, y: 5, z: 0))
        XCTAssertFalse(editing.presentedPreview?.awaitingSurface ?? true)
        await fixture.finish()
    }

    func testAnOlderExactAnswerCanNeverReplaceTheFreshTemporaryPose() async throws {
        let began = expectation(description: "Old tracking ray held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try CursorFollowFixture(gate: gate)
        let editing = fixture.editing
        await fixture.warm()
        let placement = editing.placement
        let content = try XCTUnwrap(editing.preview?.placement?.contentID)
        var points: [SIMD3<Double>] = []
        placement.track(fixture.ray(128), anchor: .zero, entityOnly: false, predicting: true, content: content, revision: editing.documentRevision) {
            points.append($0)
        } failed: {
            XCTFail($0.localizedDescription)
        }
        await fulfillment(of: [began], timeout: 4)
        placement.track(fixture.ray(145), anchor: .zero, entityOnly: false, predicting: true, content: content, revision: editing.documentRevision) {
            points.append($0)
        } failed: {
            XCTFail($0.localizedDescription)
        }
        await gate.release()
        await placement.waitForTracking()
        XCTAssertEqual(points, [SIMD3(128, 1, 0), SIMD3(145, 1, 0), SIMD3(145, 5, 0)])
        await fixture.finish()
    }

    func testFailedClickAndApplyKeepTheClickedRayInsteadOfTheEarlierHover() async throws {
        let began = expectation(description: "Earlier hover held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try CursorFollowFixture(gate: gate)
        let editing = fixture.editing
        await fixture.warm()
        editing.trackPlacement(fixture.ray(128))
        await fulfillment(of: [began], timeout: 4)
        editing.confirmPlacement(BlockRay(origin: SIMD3(145.5, 40, 0.5), direction: SIMD3(0, 1, 0)), immediately: true)
        await gate.release()
        await editing.placement.waitForTracking()
        await editing.waitForAction()
        XCTAssertEqual(editing.placement.pendingCursor?.ray.origin.x, 145.5)
        editing.apply()
        await editing.placement.waitForTracking()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertTrue(editing.previewDetail.contains("Unconfirmed"), editing.previewDetail)
        await fixture.finish()
    }

    func testFreezingAnUnconfirmedPoseCannotBypassSurfaceValidation() async throws {
        let began = expectation(description: "Unconfirmed frozen surface held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try CursorFollowFixture(gate: gate)
        let editing = fixture.editing
        await fixture.warm()
        editing.trackPlacement(fixture.ray(128))
        await fulfillment(of: [began], timeout: 4)
        editing.placement.freezePlacement()
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertFalse(editing.submitPreview(immediately: true))
        editing.apply()
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await gate.release()
        await editing.placement.waitForTracking()
        XCTAssertTrue(editing.presentedPreview?.awaitingSurface == true)
        editing.setPlacementCoordinate(.x, to: 3)
        await editing.previewWork.wait()
        XCTAssertFalse(editing.presentedPreview?.awaitingSurface ?? true)
        await fixture.finish()
    }
}
