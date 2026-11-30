import Assets
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class PlacementBodyTests: XCTestCase {
    func testTransformingTheDestinationKeepsTheOriginalSourceEntityMask() throws {
        let parent = try EntityCreation(identifier: "minecraft:pig", nbt: "{Typed:9007199254740993L}").build(at: SIMD3(0.5, 0, 0.5), dataVersion: 3955)
        guard case .compound(var fields) = parent else { return XCTFail("Expected an entity") }
        fields["Passengers"] = .list(
            type: 10, [.compound(["id": .string("minecraft:skeleton"), "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)])])])
        let entity = NBT.compound(fields)
        let captured = BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 1, 2), palette: [BlockState(name: "minecraft:stone", properties: [:])],
            indices: [UInt32](repeating: 0, count: 6), objects: [], entities: [entity])
        let source = captured.selection(at: .init(x: 12, y: 2, z: -16))
        let receipt = CapturedSelection(
            revision: 0, value: captured, dependencies: .init(columns: [:], extent: nil), request: SelectionRequest(selection: source))
        let plan = PlacementPlan(clipboard: captured, origin: source.lower, source: receipt)
        let transformed = try plan.transformed(BlockTransform(axis: .y, mirror: false))
        XCTAssertNotEqual(transformed.contentID, plan.contentID)
        XCTAssertEqual(transformed.sourceEntities, captured.entities)
        XCTAssertNotEqual(transformed.clipboard.entities, transformed.sourceEntities)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let body = try PlacementPreview.build(
            transformed.clipboard.withoutEntities, includeAir: true, creatures: true,
            source: source, sourceEntities: transformed.sourceEntities ?? [], materials: materials)
        let original = try EntityTree.renderEntities(
            EntityTree.translated([entity], by: source.lower.vector, dataVersion: captured.dataVersion, scope: captured.anchorScope))
        XCTAssertEqual(body.geometry.replacedEntities, Set(try original.map(EntityTree.renderKey)))
    }

    func testReadyBodyFollowsEveryPoseDuringAReadWithoutNewUploadsAndKeepsOneUndo() async throws {
        let began = expectation(description: "Destination held")
        let gate = PlacementBodyReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try PlacementBodyFixture(gate: gate, size: SIMD3(3, 2, 3))
        let editing = fixture.editing
        editing.retainClipboard(fixture.value)
        editing.paste()
        await editing.previewWork.wait()
        editing.movePreview(to: .init(x: 80, y: 16, z: 0))
        await fulfillment(of: [began], timeout: 5)
        let shown = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
        let buffer = try XCTUnwrap(shown.geometry?.buffer)
        let allocations = fixture.probe.snapshot
        for index in 0..<200 {
            let point = BlockPosition(x: 81 + index, y: 16, z: index % 4)
            XCTAssertTrue(editing.movePreview(to: point))
            let frame = try XCTUnwrap(editing.presentedPreview)
            XCTAssertTrue(frame.isPlacementBody)
            XCTAssertEqual(frame.proposal.placement?.origin, point)
            XCTAssertEqual(fixture.renderer.resolvePreview(frame.render)?.origin, point)
            XCTAssertEqual(fixture.renderer.resolvePreview(frame.render)?.mask.origin, point)
            XCTAssertTrue(fixture.renderer.resolvePreview(frame.render)?.geometry?.buffer === buffer)
            XCTAssertTrue(fixture.renderer.resolvePreview(frame.render)?.mask.buffer === shown.mask.buffer)
            XCTAssertNil(frame.edit)
        }
        XCTAssertEqual(fixture.probe.snapshot.count, allocations.count)
        XCTAssertEqual(fixture.probe.snapshot.bytes, allocations.bytes)
        await gate.release()
        await editing.previewWork.wait()
        XCTAssertFalse(try XCTUnwrap(editing.presentedPreview).isPlacementBody)
        XCTAssertNotNil(editing.presentedPreview?.edit)
        let destination = fixture.value.selection(at: .init(x: 280, y: 16, z: 3))
        editing.apply()
        await editing.waitForAction()
        let after = AsyncTestCheckpoint(try await editing.document.readSelection(destination))
        for y in 0..<2 {
            for z in 0..<3 {
                for x in 0..<3 {
                    let point = BlockPosition(x: x, y: y, z: z)
                    XCTAssertEqual(after.value.state(point), fixture.value.state(point))
                }
            }
        }
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = AsyncTestCheckpoint(try await editing.document.readSelection(destination))
        XCTAssertTrue(undone.value.palette.allSatisfy(\.isAir))
        editing.redo()
        await editing.waitForAction()
        let redone = AsyncTestCheckpoint(try await editing.document.readSelection(destination))
        XCTAssertEqual(redone.value.indices, after.value.indices)
        await editing.finish()
        await fixture.renderer.finish()
    }

    func testColdBodyPublishesTheLatestPoseWithoutRestartingItsUpload() async throws {
        let uploading = expectation(description: "Body upload held")
        let upload = PlacementBodyReadGate(uploading)
        let reading = expectation(description: "Exact read held")
        let read = PlacementBodyReadGate(reading)
        defer {
            Task {
                await upload.release()
                await read.release()
            }
        }
        let fixture = try PlacementBodyFixture(gate: read, size: SIMD3(3, 2, 3), uploadGate: upload)
        let editing = fixture.editing
        editing.retainClipboard(fixture.value)
        editing.paste()
        await fulfillment(of: [uploading], timeout: 5)
        for x in 80..<100 { editing.movePreview(to: .init(x: x, y: 16, z: 0)) }
        XCTAssertEqual(fixture.probe.snapshot.preparations, 1)
        XCTAssertEqual(editing.presentedPreview?.proposal.selection.lower, .init(x: 99, y: 16, z: 0))
        XCTAssertNil(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
        await upload.release()
        await editing.placementBodyWork.wait()
        await fulfillment(of: [reading], timeout: 5)
        XCTAssertEqual(fixture.renderer.resolvePreview(editing.presentedPreview?.render)?.origin, .init(x: 99, y: 16, z: 0))
        XCTAssertTrue(editing.presentedPreview?.isPlacementBody == true)
        XCTAssertEqual(fixture.probe.snapshot.preparations, 1)
        await read.release()
        await editing.previewWork.wait()
        await editing.finish()
        await fixture.renderer.finish()
    }

    func testCancelledUploadCannotReplaceTheRestartedClipboard() async throws {
        let began = expectation(description: "Old body held")
        let gate = PlacementBodyReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try PlacementBodyFixture(size: SIMD3(3, 2, 3), uploadGate: gate)
        let editing = fixture.editing
        editing.retainClipboard(fixture.value)
        editing.paste()
        await fulfillment(of: [began], timeout: 5)
        let old = editing.placementBodyWork.task
        editing.cancel()
        let next = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        editing.retainClipboard(next)
        editing.paste()
        editing.movePreview(to: .init(x: 8, y: 4, z: 0))
        await editing.previewWork.wait()
        let current = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render)?.geometry?.buffer)
        await gate.release()
        await old?.value
        XCTAssertEqual(editing.presentedPreview?.proposal.placement?.clipboard.size, SIMD3(repeating: 1))
        XCTAssertEqual(editing.presentedPreview?.proposal.selection.lower, .init(x: 8, y: 4, z: 0))
        XCTAssertTrue(fixture.renderer.resolvePreview(editing.presentedPreview?.render)?.geometry?.buffer === current)
        XCTAssertNil(editing.previewFailure, editing.previewDetail)
        await editing.finish()
        await fixture.renderer.finish()
    }

    func testTransformsAndOptionsReplaceTheBodyWhileMovementReusesIt() async throws {
        let fixture = try PlacementBodyFixture(size: SIMD3(2, 2, 3))
        let editing = fixture.editing
        editing.retainClipboard(fixture.value)
        editing.paste()
        await editing.previewWork.wait()
        editing.movePreview(to: .init(x: 8, y: 0, z: 0))
        let original = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render)?.geometry?.buffer)
        let content = try XCTUnwrap(editing.preview?.placement?.contentID)
        editing.transform(mirror: true)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNotEqual(editing.preview?.placement?.contentID, content)
        editing.movePreview(to: .init(x: 9, y: 0, z: 0))
        let transformed = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render)?.geometry?.buffer)
        XCTAssertFalse(transformed === original)
        try await acceptPasteOptions(PasteOptions(includeAir: false), for: .placement, in: editing)
        await editing.previewWork.wait()
        editing.movePreview(to: .init(x: 10, y: 0, z: 0))
        XCTAssertFalse(try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render)?.geometry?.buffer) === transformed)
        try await acceptPasteOptions(PasteOptions(copies: 2, step: SIMD3(3, 0, 0)), for: .placement, in: editing)
        XCTAssertFalse(editing.presentedPreview?.isPlacementBody == true)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.presentedPreview?.proposal.placement?.repeatCount, 2)
        XCTAssertFalse(editing.presentedPreview?.isPlacementBody == true)
        await editing.finish()
        await fixture.renderer.finish()
    }

    func testImmediateAcceptanceUsesTheBodyWithoutWaitingForExactUpload() async throws {
        let uploading = expectation(description: "Exact upload held")
        let gate = PlacementBodyReadGate(uploading)
        let accepted = expectation(description: "Placement accepted before exact upload")
        defer { Task { await gate.release() } }
        let fixture = try PlacementBodyFixture(size: SIMD3(2, 2, 3), uploadGate: gate, heldUpload: 2, changed: accepted)
        let editing = fixture.editing
        editing.retainClipboard(fixture.value)
        editing.paste()
        await fulfillment(of: [uploading], timeout: 5)
        let body = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertTrue(editing.presentedPreview?.isPlacementBody == true)
        let target = try XCTUnwrap(editing.preview?.placement).selection
        editing.apply()
        await fulfillment(of: [accepted], timeout: 5)
        let state = await editing.document.status()
        XCTAssertEqual(state.revision, 1)
        let probe = fixture.probe.snapshot
        XCTAssertEqual(probe.accepted, [try XCTUnwrap(probe.change?.commandID)])
        XCTAssertTrue(probe.acceptedRender?.geometry?.buffer === body.geometry?.buffer)
        XCTAssertTrue(try XCTUnwrap(probe.change).affected.isSuperset(of: target.columns))
        await gate.release()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await editing.finish()
        await fixture.renderer.finish()
    }

    func testMoveBodyFollowsTheDestinationWithAFixedSourceAndPreservesTypedDataThroughUndoRedo() async throws {
        let began = expectation(description: "Move destination held")
        let gate = PlacementBodyReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try PlacementBodyFixture(gate: gate, size: SIMD3(repeating: 1))
        let editing = fixture.editing
        let source = BlockPosition(x: 8, y: 2, z: 0)
        let barrel = BlockState(name: "minecraft:barrel", properties: ["facing": "up", "open": "false"])
        let object = BlockEntity(
            position: .zero, data: .compound(["id": .string("minecraft:barrel"), "Items": .list(type: 10, []), "Typed": .long(9_007_199_254_740_993)]))
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [barrel], indices: [0], objects: [object])
        _ = try await editing.document.edit([RegionEdit(selection: value.selection(at: source), pasting: value)], label: "Setup", id: UUID())
        editing.select(value.selection(at: source))
        await editing.waitForSelection()
        editing.copy(.move)
        await editing.waitForAction()
        await editing.previewWork.wait()
        editing.movePreview(to: .init(x: 80, y: 2, z: 0))
        await fulfillment(of: [began], timeout: 5)
        let initial = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
        let allocations = fixture.probe.snapshot
        for x in 81...94 {
            editing.movePreview(to: .init(x: x, y: 2, z: 0))
            let body = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
            XCTAssertTrue(editing.presentedPreview?.isPlacementBody == true)
            XCTAssertTrue(body.mask.buffer === initial.mask.buffer)
            XCTAssertTrue(body.geometry?.buffer === initial.geometry?.buffer)
            XCTAssertEqual(body.origin, .init(x: x, y: 2, z: 0))
            XCTAssertEqual(body.mask.origin, body.origin)
            XCTAssertEqual(body.sourceMaskOrigin, source)
            XCTAssertEqual(body.mask.count, 0)
            XCTAssertTrue(body.maskedColumns.isEmpty)
            XCTAssertEqual(editing.preview?.selection.lower, .init(x: x, y: 2, z: 0))
        }
        XCTAssertEqual(fixture.probe.snapshot.fields, allocations.fields)
        let untouched = AsyncTestCheckpoint(try await editing.document.readSelection(value.selection(at: source)))
        XCTAssertEqual(untouched.value.objects.first?.data["Typed"], .long(9_007_199_254_740_993))
        await gate.release()
        await editing.previewWork.wait()
        let exact = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertTrue(exact.maskedColumns.contains(source.column))
        XCTAssertTrue(exact.maskedColumns.contains(exact.origin.column))
        XCTAssertFalse(editing.presentedPreview?.isPlacementBody == true)
        editing.apply()
        await editing.waitForAction()
        let destination = value.selection(at: .init(x: 94, y: 2, z: 0))
        let moved = AsyncTestCheckpoint(try await editing.document.readSelection(destination))
        let empty = AsyncTestCheckpoint(try await editing.document.readSelection(value.selection(at: source)))
        XCTAssertEqual(moved.value.objects.first?.data["Typed"], .long(9_007_199_254_740_993))
        XCTAssertTrue(empty.value.objects.isEmpty)
        XCTAssertTrue(empty.value.state(.zero)?.isAir == true)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 2)
        editing.undo()
        await editing.waitForAction()
        let restored = AsyncTestCheckpoint(try await editing.document.readSelection(value.selection(at: source)))
        let removed = AsyncTestCheckpoint(try await editing.document.readSelection(destination))
        XCTAssertEqual(restored.value.objects.first?.data["Typed"], .long(9_007_199_254_740_993))
        XCTAssertTrue(removed.value.state(.zero)?.isAir == true)
        editing.redo()
        await editing.waitForAction()
        let redone = try await editing.document.readSelection(destination)
        let cleared = try await editing.document.readSelection(value.selection(at: source))
        XCTAssertEqual(redone.objects.first?.data["Typed"], .long(9_007_199_254_740_993))
        XCTAssertTrue(cleared.state(.zero)?.isAir == true)
        await editing.finish()
        await fixture.renderer.finish()
    }

    func testSelectedMoveRotateAndMirrorAcceptTheBodyBeforeDetailedUploadInBothModes() async throws {
        for immediate in [false, true] {
            for operation in 0..<3 {
                let uploading = expectation(description: "Transform detail held \(operation), immediate \(immediate)")
                let gate = PlacementBodyReadGate(uploading)
                let accepted = expectation(description: "Transform accepted before detail \(operation), immediate \(immediate)")
                defer { Task { await gate.release() } }
                let fixture = try PlacementBodyFixture(size: SIMD3(2, 2, 3), uploadGate: gate, heldUpload: 2, changed: accepted)
                let editing = fixture.editing
                let source = fixture.value.selection(at: .init(x: 14, y: 2, z: -2))
                _ = try await editing.document.edit([RegionEdit(selection: source, pasting: fixture.value)], label: "Setup", id: UUID())
                await editing.refreshStatus()
                editing.select(source)
                await editing.waitForSelection()
                let before = await editing.document.snapshot()
                switch operation {
                case 0: editing.blockTransform.move(source.lower + SIMD3(6, 0, 0), in: editing)
                case 1: editing.blockTransform.turn(around: .y, quarters: 1, in: editing)
                default: editing.blockTransform.mirror(around: .x, in: editing)
                }
                await fulfillment(of: [uploading], timeout: 5)
                let presentation = try XCTUnwrap(editing.presentedPreview)
                let plan = try XCTUnwrap(presentation.proposal.placement)
                let body = try XCTUnwrap(fixture.renderer.resolvePreview(presentation.render))
                XCTAssertTrue(presentation.isPlacementBody)
                XCTAssertEqual(body.origin, plan.origin)
                XCTAssertEqual(body.sourceMaskOrigin, source.lower)
                XCTAssertTrue(body.sourceMaskedColumns.isSuperset(of: source.columns))
                editing.blockTransform.finish(in: editing, immediately: immediate)
                if !immediate {
                    let pending = await editing.document.snapshot()
                    XCTAssertEqual(pending.stateDigest, before.stateDigest)
                    XCTAssertTrue(editing.canApplyPreview)
                    editing.apply()
                }
                await fulfillment(of: [accepted], timeout: 5)
                let probe = fixture.probe.snapshot
                XCTAssertEqual(probe.accepted, [try XCTUnwrap(probe.change?.commandID)])
                let retained = try XCTUnwrap(probe.acceptedRender)
                XCTAssertTrue(retained.geometry?.buffer === body.geometry?.buffer)
                XCTAssertTrue(retained.mask.buffer === body.mask.buffer)
                XCTAssertEqual(retained.origin, plan.origin)
                XCTAssertEqual(retained.sourceMaskOrigin, source.lower)
                let affected = try XCTUnwrap(probe.change).affected
                XCTAssertTrue(affected.isSuperset(of: source.columns))
                XCTAssertTrue(affected.isSuperset(of: plan.selection.columns))
                await gate.release()
                await editing.waitForAction()
                await editing.previewWork.wait()
                XCTAssertNil(editing.preview)
                let after = await editing.document.snapshot()
                let history = await editing.document.history()
                XCTAssertNotEqual(after.stateDigest, before.stateDigest)
                XCTAssertEqual(history.entries.count, 2)
                editing.undo()
                await editing.waitForAction()
                let undone = await editing.document.snapshot()
                XCTAssertEqual(undone.stateDigest, before.stateDigest)
                editing.redo()
                await editing.waitForAction()
                let redone = await editing.document.snapshot()
                XCTAssertEqual(redone.stateDigest, after.stateDigest)
                await editing.finish()
                await fixture.renderer.finish()
            }
        }
    }

    func testSelectedPaintContentReusesTheBodyAfterAcceptingThePreviousCopy() async throws {
        let began = expectation(description: "Next copy destination held")
        let gate = PlacementBodyReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try PlacementBodyFixture(gate: gate, size: SIMD3(2, 2, 3))
        let editing = fixture.editing
        editing.retainClipboard(fixture.value)
        editing.paste(stamping: true)
        editing.paste()
        await editing.previewWork.wait()
        editing.movePreview(to: .init(x: 8, y: 2, z: 0))
        let previous = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
        editing.apply()
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.placement.followsCursor)
        editing.movePreview(to: .init(x: 80, y: 2, z: 0))
        await fulfillment(of: [began], timeout: 5)
        let next = try XCTUnwrap(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertTrue(next.geometry?.buffer === previous.geometry?.buffer)
        XCTAssertTrue(next.mask.buffer === previous.mask.buffer)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await gate.release()
        await editing.previewWork.wait()
        editing.cancel()
        await editing.finish()
        await fixture.renderer.finish()
    }

    func testNoChangeCommandNeverPublishesTheProvisionalBodyAsAccepted() async throws {
        let began = expectation(description: "Empty placement destination held")
        let gate = PlacementBodyReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try PlacementBodyFixture(gate: gate, size: SIMD3(repeating: 1))
        let editing = fixture.editing
        editing.retainClipboard(fixture.value)
        editing.paste()
        editing.movePreview(to: .init(x: 80, y: 16, z: 0))
        await fulfillment(of: [began], timeout: 5)
        XCTAssertTrue(editing.presentedPreview?.isPlacementBody == true)
        XCTAssertNotNil(fixture.renderer.resolvePreview(editing.presentedPreview?.render))
        editing.apply()
        await gate.release()
        await editing.waitForAction()
        XCTAssertTrue(fixture.probe.snapshot.accepted.isEmpty)
        XCTAssertNil(fixture.probe.snapshot.change?.commandID)
        let state = await editing.document.status()
        let history = await editing.document.history()
        XCTAssertEqual(state.revision, 0)
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
        await fixture.renderer.finish()
    }
}
