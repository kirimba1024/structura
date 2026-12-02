import AppKit
import Document
import Formats
import MapsCore
import Meshing
import Rendering
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Editing
@testable import Shell
@testable import WorldModel

@MainActor final class GestureCompletionTests: XCTestCase {
    func testCancelledExpansionCannotPublishAfterItsSelectionReadFinishes() async throws {
        for replaceSelection in [false, true] {
            let began = expectation(description: "Expansion source held")
            let gate = GestureReadGate(began: began)
            let fixture = try GestureInputFixture(gate: gate)
            defer { fixture.remove() }
            fixture.editing.choose(.init(x: 18, y: 1, z: 2), extending: false)
            fixture.editing.blockTransform.expand(along: .x, by: 3, in: fixture.editing)
            fixture.editing.blockTransform.finish(in: fixture.editing, immediately: true)
            await fulfillment(of: [began], timeout: 3)
            let waiting = expectation(description: "Expansion drain started")
            let drain = Task {
                waiting.fulfill()
                await fixture.editing.blockTransform.waitUntilIdle()
            }
            await fulfillment(of: [waiting], timeout: 3)
            if replaceSelection { fixture.editing.choose(.init(x: 2, y: 1, z: 2), extending: false) } else { fixture.editing.cancel() }
            await gate.release()
            await drain.value
            await fixture.editing.blockTransform.waitUntilIdle()
            await fixture.editing.previewWork.wait()
            XCTAssertNil(fixture.editing.preview)
            let status = await fixture.document.status()
            XCTAssertFalse(status.canUndo)
            XCTAssertFalse(status.isDirty)
            await fixture.editing.finish()
        }
    }

    func testPendingEntityPreviewKeepsTheModelGizmoAndOutlineAtOnePose() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let shape = try await prepareEntityPreview(in: session)
        let held = expectation(description: "Preview worker held")
        let gate = DispatchSemaphore(value: 0)
        let blocker = Task {
            try await editing.previewPool.run {
                held.fulfill()
                gate.wait()
            }
        }
        defer { gate.signal() }
        await fulfillment(of: [held], timeout: 3)
        try moveEntityPreview(in: session, to: 20.375)
        await Task.yield()
        XCTAssertEqual(editing.preview?.displayedEntity?.position.x, 20.375)
        XCTAssertEqual(editing.sceneEntity?.position.x, 8.5)
        XCTAssertTrue(editing.sceneEntityShape === shape)
        try verifyPendingFrame(in: session, shape: shape)
        gate.signal()
        _ = try await blocker.value
        await editing.previewWork.wait()
        XCTAssertEqual(editing.sceneEntity?.position.x, 20.375)
        XCTAssertNotNil(editing.sceneEntityShape)
        await session.shutdown()
    }

    private func prepareEntityPreview(in session: DocumentSession) async throws -> EntityShape {
        let editing = try XCTUnwrap(session.editing)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(column?.entities.first)
        session.input.prefersLook = false
        session.input.active = true
        session.entityTransform.activate(in: session, entity: source)
        try moveEntityPreview(in: session, to: 8.5)
        await session.entityTransform.waitUntilIdle()
        await editing.previewWork.wait()
        return try XCTUnwrap(editing.presentedPreview?.shape)
    }

    private func moveEntityPreview(in session: DocumentSession, to x: Double) throws {
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position.x = x
        session.entityTransform.update(pose, in: session)
    }

    private func verifyPendingFrame(in session: DocumentSession, shape: EntityShape) throws {
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
        let camera = CameraSnapshot(position: SIMD3(12, 10, -12), forward: SIMD3(0, -0.4, 1), aspect: 1.6, inputAt: nil)
        viewport.layout()
        viewport.updateGizmo(camera: camera)
        let frame = viewport.sceneFrame(texture: try SceneCapture.texture(in: session), camera: camera)
        XCTAssertNotNil(frame.preview)
        XCTAssertNil(frame.hover)
        XCTAssertEqual(frame.auras.count, 1)
        XCTAssertEqual(frame.auras.first?.shape.origin, shape.origin)
        XCTAssertEqual(frame.auras.first?.followsPreview, true)
        XCTAssertEqual(viewport.gizmo.projection?.center, (shape.lower + shape.upper) / 2)
    }

    func testLatePasteConfirmationKeepsTheApplyModeChosenForItsClick() async throws {
        for immediate in [false, true] {
            let began = expectation(description: "Placement mode held")
            let gate = GestureReadGate(began: began)
            let fixture = try GestureInputFixture(gate: gate)
            defer { fixture.remove() }
            fixture.paste(immediately: immediate)
            fixture.editing.confirmPlacement(fixture.ray(18))
            await fulfillment(of: [began], timeout: 3)
            XCTAssertFalse(fixture.editing.canChangeApplyMode)
            fixture.editing.setApplyImmediately(!immediate)
            XCTAssertEqual(fixture.editing.brushModel.applyImmediately, immediate)
            fixture.editing.brushModel.applyImmediately = !immediate
            await gate.release()
            await fixture.settle()
            let history = await fixture.document.history()
            XCTAssertEqual(history.entries.count, immediate ? 1 : 0)
            XCTAssertEqual(fixture.editing.preview == nil, immediate)
            if !immediate {
                fixture.editing.apply()
                await fixture.editing.waitForAction()
            }
            fixture.editing.undo()
            await fixture.editing.waitForAction()
            let restored = try await fixture.state(18, 16)
            XCTAssertEqual(restored, "minecraft:air")
            await fixture.editing.finish()
        }
    }

    func testMouseUpIncludesTheLastPaintPointAndKeepsOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        editing.brushModel.brushRadius = 0
        editing.brushModel.placeBlocks = false
        editing.brushModel.applyImmediately = true
        editing.materialModel.blockIdentifier = "minecraft:glass"
        let mouse = GestureViewportFixture(session: session)
        defer { mouse.close() }
        try mouse.press(at: SIMD3(8.5, 1, 2.5))
        try mouse.release(at: SIMD3(14.5, 1, 2.5))
        await editing.waitForStroke()
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 0, z: 0))
        for x in 8...14 { XCTAssertEqual(column?.sections[0]?.state(x, 0, 2).name, "minecraft:glass") }
        XCTAssertEqual(column?.sections[0]?.state(15, 0, 2).name, "minecraft:stone")
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(.init(x: 0, z: 0))
        for x in 8...14 { XCTAssertEqual(restored?.sections[0]?.state(x, 0, 2).name, "minecraft:stone") }
        await session.shutdown()
    }

    func testSceneFocusLossCancelsPaintBeforeTheNextPointerEvent() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        editing.brushModel.brushRadius = 0
        editing.brushModel.placeBlocks = false
        editing.brushModel.applyImmediately = true
        editing.materialModel.blockIdentifier = "minecraft:glass"
        let mouse = GestureViewportFixture(session: session)
        defer { mouse.close() }

        try mouse.press(at: SIMD3(8.5, 1, 2.5))
        try mouse.drag(at: SIMD3(10.5, 1, 2.5))
        XCTAssertTrue(editing.brushModel.strokeActive)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: mouse.window)
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertFalse(session.input.active)
        try mouse.release(at: SIMD3(14.5, 1, 2.5))
        await editing.waitForStroke()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        for x in 8...14 { XCTAssertEqual(column?.sections[0]?.state(x, 0, 2).name, "minecraft:stone") }
        await session.shutdown()
    }

    func testWindowFocusLossReleasesFlightOnceAndKeepsTheNextInput() async throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        let mouse = GestureViewportFixture(session: session)
        defer { mouse.close() }
        let delegate = ApplicationDelegate(session: session)
        mouse.window.delegate = delegate
        session.input.prefersLook = true
        session.input.active = true
        session.camera.keys = [ViewportKey.w, ViewportKey.space]
        session.camera.inputAt = 1
        let position = session.camera.position
        let revision = session.sceneInputRevision

        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: mouse.window)
        XCTAssertEqual(session.sceneInputRevision, revision + 1)
        XCTAssertFalse(session.input.active)
        XCTAssertTrue(session.input.prefersLook)
        XCTAssertTrue(session.camera.keys.isEmpty)
        XCTAssertNil(session.camera.inputAt)
        XCTAssertEqual(session.camera.position, position)

        session.input.active = true
        session.camera.keys = [ViewportKey.w]
        session.camera.inputAt = 2
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task { @MainActor in done.resume() }
        }
        XCTAssertEqual(session.sceneInputRevision, revision + 1)
        XCTAssertTrue(session.input.active)
        XCTAssertEqual(session.camera.keys, [ViewportKey.w])
        XCTAssertEqual(session.camera.inputAt, 2)
        withExtendedLifetime(delegate) {}
    }

    func testShiftClickExtendsBlocksFromTheAnchorWithoutStartingAMove() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let anchor = BlockPosition(x: 8, y: 0, z: 2)
        let target = BlockPosition(x: 14, y: 0, z: 2)
        editing.choose(anchor, extending: false)
        await editing.waitForSelection()
        let before = try await editing.document.readSelection(BlockSelection(anchor, target))
        let mouse = GestureViewportFixture(session: session)
        defer { mouse.close() }
        try mouse.press(at: target.vector + SIMD3(0.5, 1, 0.5), modifiers: .shift)
        try mouse.release(at: target.vector + SIMD3(0.5, 1, 0.5), modifiers: .shift)
        await session.entityDrag.waitUntilIdle()
        await editing.waitForSelection()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection, BlockSelection(anchor, target))
        XCTAssertNil(editing.preview)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertFalse(editing.statusModel.isDirty)
        let after = try await editing.document.readSelection(BlockSelection(anchor, target))
        XCTAssertEqual(after.indices, before.indices)
        await session.shutdown()
    }

    func testShiftSelectionReceivesClicksOverTransformHandles() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 8, y: 0, z: 2), extending: false)
        await editing.waitForSelection()
        session.input.prefersLook = false
        session.input.active = true
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        viewport.layout()
        let camera = CameraSnapshot(position: SIMD3(20, 12, -10), forward: simd_normalize(SIMD3<Float>(-12, -12, 12)), aspect: 1.6, inputAt: nil)
        viewport.updateGizmo(camera: camera)
        let handle = try XCTUnwrap(viewport.gizmo.handles.first)
        let point = CGPoint(x: handle.start.x * 0.2 + handle.end.x * 0.8, y: handle.start.y * 0.2 + handle.end.y * 0.8)
        XCTAssertTrue(viewport.hitTest(point) === viewport.gizmo)
        session.input.shiftHeld = true
        XCTAssertTrue(viewport.hitTest(point) === viewport)
        XCTAssertFalse(viewport.gizmo.isDragging)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testMouseUpIncludesTheFractionalEntityTargetAcrossColumns() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.brushModel.applyImmediately = true
        let mouse = GestureViewportFixture(session: session)
        defer { mouse.close() }
        try mouse.press(at: SIMD3(2.1, 1, 2.5))
        try mouse.drag(at: SIMD3(8.5, 1, 2.5))
        try mouse.release(at: SIMD3(20.375, 1, 2.5), preservingDirection: true)
        await session.entityDrag.waitUntilIdle()
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 1, z: 0))
        let entity = try XCTUnwrap(column?.entities.first)
        XCTAssertEqual(entity.position.x, 20.375, accuracy: 0.00001)
        XCTAssertEqual(entity.position.y, 1, accuracy: 0.00001)
        XCTAssertEqual(entity.data["CustomCow"], .long(42))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored?.entities.map(\.data), fixture.value.entities)
        await session.shutdown()
    }

    func testRotatedEntityPreviewCanBeGrabbedByItsBodyAndMovedWithOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(column?.entities.first)
        editing.setApplyImmediately(false)
        session.entityTransform.activate(in: session, entity: source)
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.yaw = 45
        session.entityTransform.update(pose, in: session)
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.previewShape)
        session.entityDrag.begin(fixture.ray(2.1), editing: editing, session: session)
        session.entityDrag.move(fixture.ray(8.5))
        await session.entityDrag.waitUntilIdle()
        session.entityDrag.cancel(restoring: true)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.displayedEntity?.position, source.position)
        XCTAssertEqual(editing.preview?.displayedEntity?.yaw, 45)
        session.entityDrag.begin(fixture.ray(2.1), editing: editing, session: session)
        session.entityDrag.move(fixture.ray(8.5))
        session.entityDrag.release(fixture.ray(20.375))
        await session.entityDrag.waitUntilIdle()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.displayedEntity?.position.x ?? 0, 20.375, accuracy: 0.00001)
        XCTAssertEqual(editing.preview?.displayedEntity?.yaw, 45)
        editing.apply()
        await editing.waitForAction()
        let moved = try await editing.document.column(.init(x: 1, z: 0))
        XCTAssertEqual(moved?.entities.first?.data["CustomCow"], .long(42))
        XCTAssertEqual(moved?.entities.first?.yaw, 45)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored?.entities.map(\.data), fixture.value.entities)
        let other = try XCTUnwrap(restored?.entities.last)
        session.pickTarget(fixture.ray(other.position.x), extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectedEntity, other)
        XCTAssertEqual(session.entityTransform.pose(in: session)?.position, other.position)
        await session.shutdown()
    }

    func testImmediateEntityReleaseMissOrReadFailureKeepsTheLastPreparedMove() async throws {
        let fixture = try EntityMoveWorldFixture()
        defer { fixture.remove() }
        let session = fixture.session
        let editing = try await fixture.open()
        let original = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(original?.entities.first)
        let history = await editing.document.history()
        let issues = IssueLog(directory: nil, mode: .off)
        editing.issues = issues
        editing.setApplyImmediately(true)
        let miss = BlockRay(origin: SIMD3(8.375, 21, 2.5), direction: SIMD3(0, 1, 0))

        for (ray, reason) in [(miss, "No surface at the release point"), (fixture.ray(1024.5), "unavailable column")] {
            session.entityDrag.begin(fixture.ray(source.position.x), editing: editing, session: session)
            session.entityDrag.move(fixture.ray(8.375))
            await session.entityDrag.waitUntilIdle()
            await editing.previewWork.wait()
            let prepared = try XCTUnwrap(editing.presentedPreview)
            let shown = try XCTUnwrap(prepared.proposal.displayedEntity)
            XCTAssertEqual(shown.position.x, 8.375, accuracy: 0.00001)
            let id = editing.previewHistoryID

            session.entityDrag.release(ray)
            await session.entityDrag.waitUntilIdle()
            await editing.waitForAction()

            let error = try XCTUnwrap(editing.statusModel.actionError)
            XCTAssertTrue(error.contains(reason), error)
            XCTAssertEqual(issues.issues.last?.text, error)
            XCTAssertEqual(editing.previewHistoryID, id)
            XCTAssertEqual(editing.presentedPreview?.generation, prepared.generation)
            XCTAssertEqual(editing.preview?.displayedEntity, shown)
            XCTAssertTrue(editing.canApplyPreview)
            let current = try await editing.document.column(.init(x: 0, z: 0))
            let currentHistory = await editing.document.history()
            XCTAssertEqual(current?.entities, original?.entities)
            XCTAssertEqual(currentHistory, history)
            XCTAssertTrue(session.cancelGhost())
        }
        await session.shutdown()
    }

    func testEntitySnapCentersOnlyTheMovedAxisUntilTheBodyIsDragged() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let source = try XCTUnwrap(column?.entities.first)
        editing.setApplyImmediately(false)
        session.startSelecting()
        session.input.active = true
        editing.select(source)
        var pose = EntityPose(source)
        pose.position = SIMD3(2.125, 1, 3.25)
        XCTAssertTrue(session.entityTransform.update(pose, in: session))
        session.entityTransform.snap = true
        let viewport = MetalViewport(session: session)

        viewport.gizmo.started?()
        viewport.gizmo.move?(.y, SIMD3(2.125, 1.625, 3.25))
        viewport.gizmo.finished?()
        XCTAssertEqual(editing.preview?.displayedEntity?.position, SIMD3(2.125, 1.625, 3.25))

        viewport.gizmo.started?()
        viewport.gizmo.move?(.x, SIMD3(7.125, 1.625, 3.25))
        viewport.gizmo.finished?()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.displayedEntity?.position, SIMD3(7.5, 1.625, 3.25))

        let grab = BlockRay(origin: SIMD3(7.5, 5, 3.25), direction: SIMD3(0, -1, 0))
        let target = BlockRay(origin: SIMD3(10.375, 5, 4.125), direction: SIMD3(0, -1, 0))
        session.entityDrag.begin(grab, editing: editing, session: session)
        session.entityDrag.move(target)
        session.entityDrag.release(target)
        await session.entityDrag.waitUntilIdle()
        XCTAssertEqual(editing.preview?.displayedEntity?.position, SIMD3(10.5, 1, 4.5))
        await session.shutdown()
    }

    func testMouseUpIncludesTheBlockTargetAndPreservesTypedNBT() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.brushModel.applyImmediately = true
        let ray = BlockRay(origin: SIMD3(5.5, 5, 5.5), direction: SIMD3(0, -1, 0))
        let sourceTarget = try await ray.target { try await editing.document.column($0) }
        guard case .block(let hit) = sourceTarget else {
            XCTFail("The drag must start on the chest")
            await session.shutdown()
            return
        }
        XCTAssertEqual(hit.position, BlockPosition(x: 5, y: 1, z: 5))
        editing.choose(hit.position, extending: false)
        let mouse = GestureViewportFixture(session: session)
        defer { mouse.close() }
        try mouse.press(at: SIMD3(5.5, 1, 5.5))
        try mouse.drag(at: SIMD3(8.5, 1, 5.5))
        try mouse.release(at: SIMD3(20.5, 1, 5.5))
        await session.entityDrag.waitUntilIdle()
        await editing.waitForAction()
        let target = BlockPosition(x: 20, y: 1, z: 5)
        XCTAssertEqual(editing.selection?.lower, target, editing.statusModel.message)
        let column = try await editing.document.column(target.column)
        XCTAssertEqual(column?.blockEntities.first?.position, target)
        XCTAssertEqual(column?.blockEntities.first?.data["CustomChest"], .long(99))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored?.blockEntities, fixture.value.objects)
        await session.shutdown()
    }

    func testPasteConfirmationUsesItsClickDespiteFollowingPointerMotion() async throws {
        let fixture = try GestureInputFixture()
        defer { fixture.remove() }
        fixture.paste()
        fixture.editing.confirmPlacement(fixture.ray(8))
        fixture.editing.trackPlacement(fixture.ray(12))
        await fixture.settle()
        let clicked = try await fixture.state(8, 16)
        let following = try await fixture.state(12, 16)
        XCTAssertEqual(clicked, "minecraft:glass")
        XCTAssertEqual(following, "minecraft:air")
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await fixture.editing.finish()
    }

    func testPasteMissKeepsThePreviewWithoutAcceptingTheOldTarget() async throws {
        let fixture = try GestureInputFixture()
        defer { fixture.remove() }
        fixture.paste()
        let shown = fixture.editing.preview?.extent
        fixture.editing.confirmPlacement(BlockRay(origin: SIMD3(8.5, 30, 2.5), direction: SIMD3(0, 1, 0)))
        await fixture.settle()
        XCTAssertEqual(fixture.editing.preview?.extent, shown)
        XCTAssertTrue(fixture.editing.placement.followsCursor)
        let history = await fixture.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.editing.finish()
    }

    func testPasteReadFailureKeepsThePreviewAndAllowsANewClick() async throws {
        let fixture = try GestureInputFixture(failing: .init(x: 1, z: 0))
        defer { fixture.remove() }
        fixture.paste()
        fixture.editing.trackPlacement(fixture.ray(8))
        await fixture.editing.placement.waitForTracking()
        let shown = fixture.editing.preview?.extent
        fixture.editing.confirmPlacement(fixture.ray(18))
        await fixture.settle()
        XCTAssertEqual(fixture.editing.preview?.extent, shown)
        XCTAssertTrue(fixture.editing.placement.followsCursor)
        let failed = await fixture.document.history()
        XCTAssertTrue(failed.entries.isEmpty)
        fixture.editing.confirmPlacement(fixture.ray(12))
        await fixture.settle()
        let retried = try await fixture.state(12, 16)
        XCTAssertEqual(retried, "minecraft:glass")
        let accepted = await fixture.document.history()
        XCTAssertEqual(accepted.entries.count, 1)
        await fixture.editing.finish()
    }

    func testCancelRejectsALatePasteClickWhileANewClickCanFinish() async throws {
        let began = expectation(description: "Paste read started")
        let gate = GestureReadGate(began: began)
        let fixture = try GestureInputFixture(gate: gate)
        defer { fixture.remove() }
        fixture.paste()
        fixture.editing.confirmPlacement(fixture.ray(18))
        await fulfillment(of: [began], timeout: 3)
        fixture.editing.cancel()
        fixture.paste()
        fixture.editing.confirmPlacement(fixture.ray(8))
        await gate.release()
        await fixture.settle()
        let acceptedCopy = try await fixture.state(8, 16)
        let cancelledCopy = try await fixture.state(18, 16)
        XCTAssertEqual(acceptedCopy, "minecraft:glass")
        XCTAssertEqual(cancelledCopy, "minecraft:air")
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await fixture.editing.finish()
    }

    func testEarlierTrackingCannotReplaceAConfirmedClickWhenItFinishesLate() async throws {
        let began = expectation(description: "Earlier motion read started")
        let gate = GestureReadGate(began: began)
        let fixture = try GestureInputFixture(gate: gate)
        defer { fixture.remove() }
        fixture.paste()
        fixture.editing.trackPlacement(fixture.ray(18))
        let pending = Task { await fixture.editing.placement.waitForTracking() }
        await fulfillment(of: [began], timeout: 3)
        fixture.editing.confirmPlacement(fixture.ray(8))
        await fixture.settle()
        let clicked = try await fixture.state(8, 16)
        XCTAssertEqual(clicked, "minecraft:glass")
        await gate.release()
        await pending.value
        let stale = try await fixture.state(18, 16)
        XCTAssertEqual(stale, "minecraft:air")
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await fixture.editing.finish()
    }

    func testInvalidPasteTargetKeepsTheValidPreviewWithoutAcceptingIt() async throws {
        let fixture = try GestureInputFixture()
        defer { fixture.remove() }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 2048, 1), palette: [BlockState(name: "minecraft:glass", properties: [:])],
            indices: [UInt32](repeating: 0, count: 2048), objects: [])
        fixture.editing.retainClipboard(value)
        fixture.editing.brushModel.applyImmediately = true
        fixture.editing.paste()
        let shown = fixture.editing.preview?.extent
        fixture.editing.confirmPlacement(fixture.ray(8))
        await fixture.settle()
        XCTAssertEqual(fixture.editing.preview?.extent, shown)
        XCTAssertTrue(fixture.editing.placement.followsCursor)
        let history = await fixture.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.editing.finish()
    }

    func testHistoryCannotChangeWhileABrushTargetIsPending() async throws {
        let began = expectation(description: "Brush read started")
        let gate = GestureReadGate(began: began)
        let fixture = try GestureInputFixture(gate: gate)
        defer { fixture.remove() }
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await fixture.document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:gold_block", properties: [:]), id: UUID())
        let editing = fixture.editing
        await editing.refreshStatus()
        editing.brushModel.pointerTool = .paint
        editing.brushModel.brushRadius = 0
        editing.brushModel.applyImmediately = false
        editing.materialModel.blockIdentifier = "minecraft:glass"
        editing.beginStroke(fixture.ray(18))
        let pending = Task { await editing.waitForStroke() }
        await fulfillment(of: [began], timeout: 3)
        XCTAssertFalse(editing.canNavigateHistory)
        editing.restoreHistory(to: 0)
        await editing.waitForAction()
        let beforeRelease = await fixture.document.status()
        XCTAssertTrue(beforeRelease.canUndo)
        XCTAssertFalse(beforeRelease.canRedo)
        await gate.release()
        await pending.value
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.waitForAction()
        XCTAssertFalse(editing.brushModel.strokeActive)
        XCTAssertNotNil(editing.preview)
        let original = try await fixture.state(18, 15)
        XCTAssertEqual(original, "minecraft:stone")
        editing.cancel()
        editing.undo()
        await editing.waitForAction()
        let state = await fixture.document.status()
        XCTAssertTrue(state.canRedo)
        XCTAssertFalse(state.canUndo)
        await editing.finish()
    }

    func testPasteAllowsUndoAndRedoThroughTheSharedCommands() async throws {
        let fixture = try GestureInputFixture()
        defer { fixture.remove() }
        fixture.paste(stamping: true)
        fixture.editing.stamp(fixture.ray(8))
        await fixture.editing.placement.waitForStamping()
        await fixture.editing.waitForAction()
        XCTAssertTrue(EditorCommand.undo.enabled(in: fixture.editing))
        EditorCommand.undo.perform(in: fixture.editing)
        await fixture.editing.waitForAction()
        let undone = try await fixture.state(8, 16)
        XCTAssertEqual(undone, "minecraft:air")
        XCTAssertTrue(fixture.editing.isStamping)
        XCTAssertTrue(EditorCommand.redo.enabled(in: fixture.editing))
        EditorCommand.redo.perform(in: fixture.editing)
        await fixture.editing.waitForAction()
        let redone = try await fixture.state(8, 16)
        XCTAssertEqual(redone, "minecraft:glass")
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await fixture.editing.finish()
    }

    func testCopiedStructurePaintsContinuouslyInIsolateAndGrowsWithOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.setApplyImmediately(true)
        let source = try XCTUnwrap(root.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let sourceRevision = source.documentRevision
        source.select(.init(.zero, .init(x: 2, y: 0, z: 2)))
        root.showIsolate()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(room.editing)
        editing.perform { document, id in
            try await document.fill(.init(.zero, .zero), with: .init(name: "minecraft:glass", properties: [:]), id: id)
        }
        await editing.waitForAction()
        editing.select(.init(.zero, .zero))
        room.copySelection()
        await editing.waitForAction()
        room.pasteClipboard()
        XCTAssertEqual(room.editorMode, .paint)
        XCTAssertTrue(room.isIsolatedWorkspace)
        XCTAssertEqual(room.selectedPointerTool, .paint)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNotNil(editing.paintClipboard)
        XCTAssertNil(editing.preview)
        let before = await editing.document.history()
        let input = GestureViewportFixture(session: room)
        defer { input.close() }
        try input.press(at: SIMD3(0.5, 0, 4.5))
        XCTAssertTrue(
            editing.placement.drawingStructureStroke,
            "Input: \(room.input); pointer: \(String(describing: room.selectedPointerTool)); \(editing.statusModel.message)")
        try input.drag(at: SIMD3(7.5, 0, 4.5))
        try input.release(at: SIMD3(7.5, 0, 4.5))
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        let after = await editing.document.history()
        XCTAssertEqual(after.entries.count, before.entries.count + 1)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        for x in 0...7 { XCTAssertEqual(column?.sections[0]?.state(x, 0, 4).name, "minecraft:glass") }
        XCTAssertTrue(editing.documentBounds?.contains(.init(x: 7, y: 0, z: 4)) == true)
        XCTAssertNil(editing.preview)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 0, z: 0))
        for x in 0...7 { XCTAssertEqual(undone?.sections[0]?.state(x, 0, 4).name ?? "minecraft:air", "minecraft:air") }
        editing.redo()
        await editing.waitForAction()
        let redone = try await editing.document.column(.init(x: 0, z: 0))
        for x in 0...7 { XCTAssertEqual(redone?.sections[0]?.state(x, 0, 4).name, "minecraft:glass") }
        XCTAssertEqual(source.documentRevision, sourceRevision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }
}

@MainActor struct EntityMoveWorldFixture {
    let world: URL
    let session: DocumentSession
    var entityFile: URL { world.appendingPathComponent("entities/r.0.0.mca") }

    init() throws {
        world = try makeTestWorld()
        let node: NBT = .compound([
            "id": .string("minecraft:cow"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(3.5), .double(16), .double(2.5)]),
        ])
        let entities: NBT = .compound([
            "DataVersion": .int(3955), "Position": .ints([0, 0]), "Entities": .list(type: 10, [node]),
        ])
        try AnvilWriter.write([.init(x: 0, z: 0): NBTWriter.encode(entities)], to: world.appendingPathComponent("entities"))
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Entity move")])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("logs").path]))
    }

    func open() async throws -> EditingSession {
        session.open(world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        return try XCTUnwrap(session.editing, session.details)
    }

    func ray(_ x: Double) -> BlockRay { BlockRay(origin: SIMD3(x, 21, 2.5), direction: SIMD3(0, -1, 0)) }
    func remove() { try? FileManager.default.removeItem(at: world) }
}

@MainActor private final class GestureViewportFixture {
    let session: DocumentSession
    let window: NSWindow
    let viewport: MetalViewport

    init(session: DocumentSession) {
        self.session = session
        window = GestureTestWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        viewport = MetalViewport(session: session)
        window.contentView = viewport
        viewport.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        window.makeFirstResponder(viewport)
        session.startSelecting()
    }

    func press(at point: SIMD3<Double>, modifiers: NSEvent.ModifierFlags = []) throws {
        session.camera.position = point + SIMD3(0, 4, 0)
        session.camera.yaw = 0
        session.camera.pitch = 90
        viewport.mouseDown(with: try event(.leftMouseDown, modifiers: modifiers))
    }

    func drag(at point: SIMD3<Double>) throws {
        session.camera.position = point + SIMD3(0, 4, 0)
        viewport.mouseDragged(with: try event(.leftMouseDragged, x: 110))
    }

    func release(at point: SIMD3<Double>, modifiers: NSEvent.ModifierFlags = [], preservingDirection: Bool = false) throws {
        if preservingDirection {
            session.camera.position = point + SIMD3(0, 4, 0)
        } else {
            session.camera.position = point + SIMD3(4 * tan(.pi / 180), 4, 0)
            session.camera.yaw = 90
            session.camera.pitch = 89
        }
        viewport.mouseUp(with: try event(.leftMouseUp, modifiers: modifiers))
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    private func event(_ type: NSEvent.EventType, x: Double = 100, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: x, y: 100), modifierFlags: modifiers, timestamp: 1,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    }
}

@MainActor private final class GestureTestWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

@MainActor private final class GestureInputFixture {
    let world: URL
    let document: WorldDocument
    let editing: EditingSession

    init(gate: GestureReadGate? = nil, failing: ColumnAddress? = nil) throws {
        world = try makeTestWorld()
        document = WorldDocument(world: world) { address in
            if address == failing { throw WorldError.invalid("Fixture column is unreadable") }
            if address == ColumnAddress(x: 1, z: 0) { await gate?.wait() }
            guard address.z == 0, (0...1).contains(address.x) else { return nil }
            let column = ChunkColumn(
                address: address, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))],
                sourceBytes: 0, fingerprint: 0)
            return DocumentSource(column: column, digest: Data([UInt8(address.x)]))
        }
        editing = EditingSession(document: document) { _ in }
    }

    func paste(stamping: Bool = false, immediately: Bool = true) {
        editing.retainClipboard(
            BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:glass", properties: [:])], indices: [0], objects: []))
        editing.brushModel.applyImmediately = immediately
        editing.paste(stamping: stamping)
    }

    func ray(_ x: Int) -> BlockRay { BlockRay(origin: SIMD3(Double(x) + 0.5, 30, 2.5), direction: SIMD3(0, -1, 0)) }

    func state(_ x: Int, _ y: Int) async throws -> String {
        let column = try await document.column(.init(x: x / 16, z: 0))
        return (column?.sections[y / 16]?.state(x % 16, y % 16, 2) ?? .air).name
    }

    func settle() async {
        await editing.placement.waitForTracking()
        await editing.waitForAction()
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}

private actor GestureReadGate {
    private let began: XCTestExpectation
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(began: XCTestExpectation) { self.began = began }
    func wait() async {
        guard !opened else { return }
        await withCheckedContinuation { waiter in
            if waiters.isEmpty { began.fulfill() }
            waiters.append(waiter)
        }
    }
    func release() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}
