import AppKit
import Document
import Formats
import Meshing
import Observation
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Editing
@testable import Shell

@MainActor final class ApplyGestureQueueTests: XCTestCase {
    func testPaintAndEraseKeepNewGesturesTurnsAndReleaseDuringApplyWithSeparateUndo() async throws {
        for tool in [PointerTool.paint, .erase] {
            let fixture = try BrushPathFixture()
            let editing = fixture.editing
            editing.brushModel.pointerTool = tool
            editing.setApplyImmediately(true)
            let gate = holdApply(editing)
            defer { Task { await gate.release() } }
            let availabilityChanged = expectation(description: "Save observes pending gestures")
            withObservationTracking {
                _ = EditorCommand.save.disabledReason(in: editing)
            } onChange: {
                availabilityChanged.fulfill()
            }
            for (x, z) in [(8, 8), (24, 24), (40, 40)] {
                editing.beginStroke(fixture.ray(x, z))
                editing.sampleStroke(fixture.ray(x + 4, z))
                editing.releaseStroke(fixture.ray(x + 4, z + 4))
            }
            XCTAssertEqual(editing.pendingBrushGestures, 3)
            XCTAssertEqual(editing.pendingBrushSamples, 9)
            XCTAssertNotNil(EditorCommand.save.disabledReason(in: editing))
            await fulfillment(of: [availabilityChanged], timeout: 1)
            await gate.release()
            await editing.waitForBrushGestures()
            XCTAssertEqual(editing.pendingBrushGestures, 0)
            XCTAssertEqual(editing.pendingBrushSamples, 0)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 4, editing.statusModel.message)
            for index in (0..<3).reversed() {
                let x = [8, 24, 40][index]
                let z = x
                let value = try await editing.document.readSelection(fixture.area)
                let state = tool == .erase ? "minecraft:air" : "minecraft:dirt"
                for step in 0...4 {
                    XCTAssertEqual(value.state(.init(x: x + step, y: 0, z: z))?.name, state)
                    XCTAssertEqual(value.state(.init(x: x + 4, y: 0, z: z + step))?.name, state)
                }
                editing.undo()
                await editing.waitForAction()
                let restored = try await editing.document.readSelection(fixture.area)
                XCTAssertEqual(restored.state(.init(x: x + 4, y: 0, z: z + 4))?.name, "minecraft:stone")
            }
            await editing.finish()
        }
    }

    func testStructureStrokesKeepEveryCopyAndOneUndoPerGestureDuringApply() async throws {
        let fixture = try structurePathFixture()
        let editing = fixture.editing
        editing.setApplyImmediately(true)
        let gate = holdApply(editing)
        defer { Task { await gate.release() } }
        for x in [8, 24, 40] {
            XCTAssertTrue(editing.beginStructureStroke(fixture.ray(x, 8)))
            editing.sampleStructureStroke(fixture.ray(x + 2, 8))
            editing.releaseStructureStroke(fixture.ray(x + 2, 10))
        }
        XCTAssertEqual(editing.pendingBrushGestures, 3)
        XCTAssertFalse(editing.receivingStructureStroke)
        await gate.release()
        await editing.waitForBrushGestures()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 4, editing.statusModel.message)
        let value = try await editing.document.readSelection(fixture.area)
        for x in [8, 24, 40] {
            for point in [(x, 8), (x + 1, 8), (x + 2, 8), (x + 2, 9), (x + 2, 10)] {
                XCTAssertEqual(value.state(.init(x: point.0, y: 1, z: point.1))?.name, "minecraft:dirt")
            }
        }
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(fixture.area)
        XCTAssertEqual(restored.state(.init(x: 42, y: 1, z: 10))?.name, "minecraft:air")
        XCTAssertEqual(restored.state(.init(x: 26, y: 1, z: 10))?.name, "minecraft:dirt")
        await editing.finish()
    }

    func testFinishedGesturesAreKeptBeforeTheFirstApplyHasStarted() async throws {
        let began = expectation(description: "First stroke read held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try BrushPathFixture(gate: gate)
        let editing = fixture.editing
        editing.setApplyImmediately(true)
        editing.beginStroke(fixture.ray(8, 8))
        await fulfillment(of: [began], timeout: 3)
        editing.releaseStroke(fixture.ray(10, 8))
        for x in [24, 40] {
            editing.beginStroke(fixture.ray(x, 8))
            editing.releaseStroke(fixture.ray(x + 2, 8))
        }
        XCTAssertEqual(editing.pendingBrushGestures, 2)
        await gate.release()
        await editing.waitForBrushGestures()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 3, editing.statusModel.message)
        let value = try await editing.document.readSelection(fixture.area)
        for x in [8, 24, 40] { XCTAssertEqual(value.state(.init(x: x + 2, y: 0, z: 8))?.name, "minecraft:dirt") }
        await editing.finish()
    }

    func testPinnedCopyKeepsTheNextGestureAndReleaseAcrossItsRealApply() async throws {
        let began = expectation(description: "Pinned copy Apply held after accepting data")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try BrushPathFixture(changeGate: gate)
        let editing = fixture.editing
        editing.retainClipboard(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:dirt", properties: [:])], indices: [0], objects: []))
        editing.paste(stamping: true)
        editing.setApplyImmediately(false)
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(8, 8)))
        editing.releaseStructureStroke(fixture.ray(8, 8))
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.preview?.isPlacement == true)
        editing.apply()
        await fulfillment(of: [began], timeout: 3)
        XCTAssertTrue(editing.busy)
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(24, 8)))
        XCTAssertEqual(editing.pendingBrushGestures, 1)
        await gate.release()
        await editing.waitForBrushGestures()
        XCTAssertTrue(editing.receivingStructureStroke)
        editing.releaseStructureStroke(fixture.ray(24, 8))
        await editing.waitForBrushGestures()
        let next = try XCTUnwrap(editing.preview?.placement, editing.statusModel.message)
        XCTAssertEqual(next.origin, BlockPosition(x: 24, y: 1, z: 8))
        let firstHistory = await editing.document.history()
        XCTAssertEqual(firstHistory.entries.count, 1)
        let first = try await editing.document.readSelection(fixture.area)
        XCTAssertEqual(first.state(.init(x: 8, y: 1, z: 8))?.name, "minecraft:dirt")
        XCTAssertEqual(first.state(.init(x: 24, y: 1, z: 8))?.name, "minecraft:air")
        editing.apply()
        await editing.waitForBrushGestures()
        let secondHistory = await editing.document.history()
        XCTAssertEqual(secondHistory.entries.count, 2)
        let second = try await editing.document.readSelection(fixture.area)
        XCTAssertEqual(second.state(.init(x: 24, y: 1, z: 8))?.name, "minecraft:dirt")
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(fixture.area)
        XCTAssertEqual(restored.state(.init(x: 8, y: 1, z: 8))?.name, "minecraft:dirt")
        XCTAssertEqual(restored.state(.init(x: 24, y: 1, z: 8))?.name, "minecraft:air")
        await editing.finish()
    }

    func testRefusedStructureStrokeDiscardsFollowingQueuedGestures() async throws {
        let fixture = try structurePathFixture()
        let editing = fixture.editing
        editing.setApplyImmediately(true)
        let gate = holdApply(editing)
        defer { Task { await gate.release() } }
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(8, 8)))
        editing.sampleStructureStroke(fixture.ray(40, 8))
        editing.releaseStructureStroke(fixture.ray(40, 40))
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(56, 56)))
        editing.releaseStructureStroke(fixture.ray(56, 56))
        await gate.release()
        await editing.waitForBrushGestures()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(editing.pendingBrushGestures, 0)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.message.contains("copies"), editing.statusModel.message)
        let value = try await editing.document.readSelection(fixture.area)
        XCTAssertEqual(value.state(.init(x: 56, y: 1, z: 56))?.name, "minecraft:air")
        await editing.finish()
    }

    func testQueuedEntityCopiesKeepPassengersTypedDataAndDistinctIdentities() async throws {
        let fixture = try BrushPathFixture()
        let editing = fixture.editing
        let node: NBT = .compound([
            "id": .string("minecraft:cow"), "Pos": .list(type: 6, [.double(0.25), .double(0), .double(0.75)]),
            "UUID": .ints([1, 2, 3, 4]), "ForeignLong": .long(9_007_199_254_740_993),
            "Passengers": .list(
                type: 10,
                [
                    .compound([
                        "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(0.25), .double(1), .double(0.75)]),
                        "UUID": .ints([5, 6, 7, 8]), "ForeignShort": .short(123),
                    ])
                ]),
        ])
        editing.retainClipboard(
            BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: [node],
                entityScope: .entity))
        editing.paste(stamping: true)
        editing.setApplyImmediately(true)
        let gate = holdApply(editing)
        defer { Task { await gate.release() } }
        for x in [8, 24] {
            XCTAssertTrue(editing.beginStructureStroke(fixture.ray(x, 8)))
            editing.releaseStructureStroke(fixture.ray(x, 8))
        }
        await gate.release()
        await editing.waitForBrushGestures()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 3, editing.statusModel.message)
        let snapshot = await editing.document.snapshot()
        let cows = snapshot.entities.values.flatMap { $0 }.filter { $0.id == "minecraft:cow" }
        XCTAssertEqual(cows.count, 2)
        XCTAssertEqual(Set(cows.compactMap { EntityIdentity($0.data) }).count, 2)
        for cow in cows {
            XCTAssertNotEqual(EntityIdentity(cow.data), EntityIdentity(node))
            XCTAssertEqual(cow.data["ForeignLong"], .long(9_007_199_254_740_993))
            guard case .list(type: 10, let passengers)? = cow.data["Passengers"], let passenger = passengers.first else {
                return XCTFail("The queued entity lost its passenger")
            }
            XCTAssertEqual(passenger["ForeignShort"], .short(123))
        }
        await editing.finish()
    }

    func testViewportDeliversQueuedStructureDragAndReleaseWithoutAWindow() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        editing.setApplyImmediately(true)
        editing.retainClipboard(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:dirt", properties: [:])], indices: [0], objects: []))
        editing.paste(stamping: true)
        editing.placement.spacing = 1
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewport.layout()
        session.camera.position = SIMD3(12.5, 20, 4.5)
        session.camera.pitch = 90
        session.input.active = true
        session.input.prefersLook = false
        let gate = holdApply(editing)
        defer { Task { await gate.release() } }
        func event(_ type: NSEvent.EventType, _ x: Double) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: 300), modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 0))
        }
        viewport.mouseDown(with: try event(.leftMouseDown, 360))
        viewport.mouseDragged(with: try event(.leftMouseDragged, 400))
        viewport.mouseUp(with: try event(.leftMouseUp, 440))
        XCTAssertEqual(editing.pendingBrushGestures, 1)
        XCTAssertEqual(editing.pendingBrushSamples, 3)
        await gate.release()
        await editing.waitForBrushGestures()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 2, editing.statusModel.message)
        XCTAssertNil(viewport.window)
        XCTAssertEqual(editing.pendingBrushGestures, 0)
        await session.shutdown()
    }

    func testEachReturnPressAppliesOneQueuedPreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        session.input.active = true
        session.input.prefersLook = false
        editing.brushModel.placeBlocks = false
        editing.materialModel.blockIdentifier = "minecraft:dirt"
        editing.setApplyImmediately(false)
        let viewport = MetalViewport(session: session)
        func press(_ key: UInt16, repeated: Bool = false) throws {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: repeated, keyCode: key))
            viewport.keyDown(with: event)
        }
        let gate = holdApply(editing)
        defer { Task { await gate.release() } }
        for x in [8.5, 24.5] {
            editing.beginStroke(fixture.ray(x))
            editing.releaseStroke(fixture.ray(x + 2))
        }
        await gate.release()
        await editing.waitForBrushGestures()
        var history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(editing.pendingBrushGestures, 1)
        try press(ViewportKey.enter)
        await editing.waitForBrushGestures()
        history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 2)
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(editing.pendingBrushGestures, 0)
        try press(ViewportKey.enter, repeated: true)
        try press(ViewportKey.keypadEnter, repeated: true)
        await editing.waitForBrushGestures()
        history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 2)
        XCTAssertNotNil(editing.preview)
        try press(ViewportKey.keypadEnter)
        await editing.waitForBrushGestures()
        history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 3)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testNoChangePaintStrokeLetsTheNextQueuedPreviewAppear() async throws {
        let applying = expectation(description: "First stroke Apply held")
        let gate = BrushPathReadGate(applying)
        defer { Task { await gate.release() } }
        let fixture = try BrushPathFixture(changeGate: gate)
        let editing = fixture.editing
        editing.setApplyImmediately(false)
        let first = BlockPosition(x: 8, y: 0, z: 8)
        let next = BlockPosition(x: 9, y: 0, z: 8)

        editing.beginStroke(fixture.ray(first.x, first.z))
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.previewWork.wait()
        editing.apply()
        await fulfillment(of: [applying], timeout: 3)

        for point in [first, next] {
            editing.beginStroke(fixture.ray(point.x, point.z))
            editing.releaseStroke()
        }
        XCTAssertEqual(editing.pendingBrushGestures, 2)
        await gate.release()
        await editing.waitForBrushGestures()
        XCTAssertEqual(editing.pendingBrushGestures, 0)
        XCTAssertEqual(try editing.preview?.validatedEdits().first?.cells, [next])
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        let firstApplied = await editing.document.history()
        XCTAssertEqual(firstApplied.cursor, 1)

        editing.apply()
        await editing.waitForAction()
        let bothApplied = await editing.document.history()
        XCTAssertEqual(bothApplied.entries.count, 2)
        let both = try await editing.document.readSelection(fixture.area)
        fixture.verify(both, cells: [first, next], state: "minecraft:dirt")
        let remaining: [Set<BlockPosition>] = [[first], []]
        for cells in remaining {
            editing.undo()
            await editing.waitForAction()
            let value = try await editing.document.readSelection(fixture.area)
            fixture.verify(value, cells: cells, state: "minecraft:dirt")
        }
        await editing.finish()
    }

    func testCancelAndContentChangeDiscardPendingGesturesAndTheirLateRelease() async throws {
        for changeContent in [false, true] {
            let fixture = try BrushPathFixture()
            let editing = fixture.editing
            editing.setApplyImmediately(true)
            let gate = holdApply(editing)
            defer { Task { await gate.release() } }
            editing.beginStroke(fixture.ray(8, 8))
            editing.sampleStroke(fixture.ray(16, 8))
            if changeContent { editing.chooseMaterial("minecraft:stone") } else { editing.cancel() }
            editing.releaseStroke(fixture.ray(24, 8))
            await gate.release()
            await editing.waitForBrushGestures()
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertEqual(editing.pendingBrushSamples, 0)
            let value = try await editing.document.readSelection(fixture.area)
            XCTAssertEqual(value.state(.init(x: 24, y: 0, z: 8))?.name, "minecraft:stone")
            await editing.finish()
        }
    }

    func testFailedApplyDoesNotReplayPendingInput() async throws {
        let fixture = try BrushPathFixture()
        let editing = fixture.editing
        editing.setApplyImmediately(true)
        let gate = holdApply(editing, failing: true)
        defer { Task { await gate.release() } }
        editing.beginStroke(fixture.ray(8, 8))
        editing.releaseStroke(fixture.ray(24, 8))
        await gate.release()
        await editing.waitForBrushGestures()
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(editing.pendingBrushGestures, 0)
        XCTAssertNil(editing.preview)
        await editing.finish()
    }

    func testPendingGestureAndSampleLimitsKeepAlreadyAcceptedEdit() async throws {
        for sampleLimit in [false, true] {
            let fixture = try BrushPathFixture()
            let editing = fixture.editing
            editing.setApplyImmediately(true)
            let gate = holdApply(editing)
            defer { Task { await gate.release() } }
            if sampleLimit {
                editing.beginStroke(fixture.ray(8, 8))
                for _ in 0..<BrushStrokeSamples.capacity { editing.sampleStroke(fixture.ray(24, 8)) }
            } else {
                for _ in 0...64 {
                    editing.beginStroke(fixture.ray(8, 8))
                    editing.releaseStroke()
                }
            }
            XCTAssertEqual(editing.pendingBrushSamples, 0)
            XCTAssertEqual(editing.pendingBrushGestures, 0)
            XCTAssertTrue(editing.statusModel.message.contains("queue is full"), editing.statusModel.message)
            await gate.release()
            await editing.waitForBrushGestures()
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            await editing.finish()
        }
    }

    func testApplyAcceptsExactDataWhilePreviewUploadIsHeld() async throws {
        let began = expectation(description: "Preview upload held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try BrushPathFixture(previewGate: gate)
        let editing = fixture.editing
        editing.beginStroke(fixture.ray(8, 8))
        editing.releaseStroke(fixture.ray(16, 8))
        await editing.waitForStroke()
        await fulfillment(of: [began], timeout: 3)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.apply()
        let accepted = expectation(description: "Apply completed without preview upload")
        let action = Task {
            await editing.waitForAction()
            accepted.fulfill()
        }
        await fulfillment(of: [accepted], timeout: 3)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1, editing.statusModel.message)
        let value = try await editing.document.readSelection(fixture.area)
        for x in 8...16 { XCTAssertEqual(value.state(.init(x: x, y: 0, z: 8))?.name, "minecraft:dirt") }
        await gate.release()
        await action.value
        await editing.finish()
    }

    private func holdApply(_ editing: EditingSession, failing: Bool = false) -> BrushPathReadGate {
        let gate = BrushPathReadGate(XCTestExpectation(description: "Apply held"))
        let seed = RegionEdit(selection: BlockSelection(.zero, .zero), state: .air)
        editing.perform(label: "Preceding Apply") { document, id in
            await gate.wait()
            if failing { throw WorldError.invalid("Held Apply refused") }
            return try await document.edit([seed], label: "Preceding Apply", id: id)
        }
        XCTAssertTrue(editing.busy)
        return gate
    }
}
