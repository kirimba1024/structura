import Assets
import Formats
import Meshing
import Observation
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Document
@testable import Editing
@testable import Shell

@MainActor final class PreparedEditWorkflowTests: XCTestCase {
    private let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])
    private let point = BlockPosition(x: 1, y: 1, z: 1)
    private var materials: MaterialLibrary { MaterialLibrary(textures: [], layers: ["stone": 0, "dirt": 1, "glass": 2]) }

    func testReadinessNotifiesViewsWhenTheSameProposalIsPreparedAgain() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let entered = expectation(description: "Refreshed preview reached publication")
        let gate = PreparedPreviewGate(began: entered, skipping: 1)
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                await gate.show(geometry)
                return nil
            }
        ) { _ in }
        editing.exportMaterials = materials
        editing.replacePreview(.edit(RegionEdit(selection: BlockSelection(point, point), state: dirt)), accepting: nil)
        await editing.previewWork.wait()
        let generation = editing.previewGeneration
        let preparing = expectation(description: "Views observe preview preparation")
        withObservationTracking {
            _ = editing.replacingPresentedPreview
        } onChange: {
            preparing.fulfill()
        }
        editing.updatePreviewGeometry()
        await fulfillment(of: [entered, preparing], timeout: 5)
        XCTAssertGreaterThan(editing.previewGeneration, generation)
        XCTAssertTrue(editing.replacingPresentedPreview)
        let ready = expectation(description: "Views observe the current preview")
        withObservationTracking {
            _ = editing.replacingPresentedPreview
        } onChange: {
            ready.fulfill()
        }
        await gate.release()
        await editing.previewWork.wait()
        await fulfillment(of: [ready], timeout: 5)
        XCTAssertFalse(editing.replacingPresentedPreview)
        XCTAssertTrue(EditorCommand.apply.enabled(in: editing))
        await editing.finish()
    }

    func testSceneApplyWaitsForTheReplacementPreviewAndUsesItsExactCommand() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let entered = expectation(description: "Replacement preview reached publication")
        let gate = PreparedPreviewGate(began: entered, skipping: 1)
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                await gate.show(geometry)
                return nil
            }
        ) { _ in }
        editing.exportMaterials = materials
        let selection = BlockSelection(point, point)
        editing.replacePreview(.edit(RegionEdit(selection: selection, state: dirt), label: "Previous"), accepting: nil)
        await editing.previewWork.wait()
        let original = try XCTUnwrap(editing.presentedPreview?.edit)
        let revision = await document.revision
        editing.replacePreview(.edit(RegionEdit(selection: selection, state: glass), label: "Current"), accepting: nil)
        await fulfillment(of: [entered], timeout: 5)
        XCTAssertTrue(editing.replacingPresentedPreview)
        XCTAssertEqual(editing.presentedPreview?.proposal.label, "Previous")
        XCTAssertEqual(editing.preview?.label, "Current")
        XCTAssertTrue(editing.canApplyPreview)
        XCTAssertEqual(EditorCommand.apply.disabledReason(in: editing), "Updating preview. Wait for the current result before applying")
        XCTAssertTrue(EditorCommand.cancel.enabled(in: editing))
        EditorCommand.apply.perform(in: editing)
        await editing.waitForAction()
        let unchanged = await document.revision
        XCTAssertEqual(unchanged, revision)
        await gate.release()
        await editing.previewWork.wait()
        let current = try XCTUnwrap(editing.presentedPreview?.edit)
        XCTAssertFalse(editing.replacingPresentedPreview)
        XCTAssertNotEqual(current.command.identifier, original.command.identifier)
        XCTAssertTrue(EditorCommand.apply.enabled(in: editing))
        EditorCommand.apply.perform(in: editing)
        await editing.waitForAction()
        let column = try await document.column(point.column)
        let history = await document.history()
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(history.entries.last?.commandID, current.command.identifier)
        await editing.finish()
    }

    func testCancelDuringReplacementPreventsLateReadinessAndKeepsTheSource() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let entered = expectation(description: "Replacement preview reached publication")
        let gate = PreparedPreviewGate(began: entered, skipping: 1)
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                await gate.show(geometry)
                return nil
            }
        ) { _ in }
        editing.exportMaterials = materials
        let selection = BlockSelection(point, point)
        editing.replacePreview(.edit(RegionEdit(selection: selection, state: dirt)), accepting: nil)
        await editing.previewWork.wait()
        let revision = await document.revision
        editing.replacePreview(.edit(RegionEdit(selection: selection, state: glass)), accepting: nil)
        await fulfillment(of: [entered], timeout: 5)
        let pending = editing.previewWork.task
        XCTAssertTrue(editing.replacingPresentedPreview)
        EditorCommand.cancel.perform(in: editing)
        XCTAssertFalse(editing.replacingPresentedPreview)
        XCTAssertNil(editing.preview)
        await gate.release()
        await pending?.value
        await editing.previewWork.wait()
        XCTAssertNil(editing.presentedPreview)
        XCTAssertNil(editing.previewFailure)
        XCTAssertFalse(editing.replacingPresentedPreview)
        let after = await document.revision
        let history = await document.history()
        XCTAssertEqual(after, revision)
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    func testDelayedValidatedPreviewCannotPublishAfterCancelReplacementOrRetirement() async throws {
        for action in 0..<3 {
            let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
            defer { fixture.remove() }
            let document = try await fixture.document()
            let editing = EditingSession(document: document) { _ in }
            let selection = BlockSelection(point, point)
            editing.replacePreview(.edit(RegionEdit(selection: selection, state: dirt), label: "Original", brush: true), accepting: editing.previewDataInput)
            await editing.previewWork.wait()
            let presentation = try XCTUnwrap(editing.presentedPreview)
            let prepared = try XCTUnwrap(presentation.edit)
            let detail = editing.previewDetail
            let entered = expectation(description: "Document validation finished")
            let gate = PreviewPublicationGate(entered)
            var published = false
            editing.previewWork.start { request in
                let matches = await document.matches(prepared)
                XCTAssertTrue(matches)
                await gate.pause()
                published = editing.publishPreview(presentation, detail: "Late result", failure: "Late failure", request: request)
            }
            let pending = try XCTUnwrap(editing.previewWork.task)
            await fulfillment(of: [entered], timeout: 5)
            switch action {
            case 0: editing.cancel()
            case 1:
                editing.replacePreview(
                    .edit(RegionEdit(selection: selection, state: glass), label: "Replacement", brush: true), accepting: editing.previewDataInput)
            default: editing.retire()
            }
            await gate.release()
            await pending.value
            await editing.previewWork.wait()
            XCTAssertFalse(published)
            XCTAssertNil(editing.previewFailure)
            if action == 0 {
                XCTAssertNil(editing.presentedPreview)
            } else if action == 1 {
                XCTAssertEqual(editing.presentedPreview?.proposal.label, "Replacement")
            } else {
                XCTAssertEqual(editing.previewDetail, detail)
            }
            let state = await document.status()
            XCTAssertFalse(state.isDirty)
            XCTAssertFalse(state.canUndo)
            await editing.finish()
        }
    }

    func testApplyAcceptsTheShownCommandAndItsEntityIdentitiesThenSaveAndUndo() async throws {
        let root = try EntityCreation(identifier: "minecraft:cow", nbt: #"{"mod:data":7L}"#).build(at: SIMD3(0.25, 0, 0.5), dataVersion: 3955)
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [dirt], indices: [0], objects: [], entities: [root])
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        editing.exportMaterials = try await Task.detached { try TestResources.materials() }.value
        editing.replacePreview(.placement(PlacementPlan(clipboard: value, origin: point)), accepting: editing.previewDataInput)
        await editing.previewWork.wait()
        let prepared = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
        let expected = try XCTUnwrap(prepared.command.entities?.first?.after.first)
        XCTAssertNotEqual(EntityIdentity(expected.data), EntityIdentity(root))
        let before = await document.status()
        XCTAssertFalse(before.canUndo)
        XCTAssertFalse(before.isDirty)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.apply()
        await editing.waitForAction()
        let history = await document.history()
        let accepted = try await document.column(point.column)
        XCTAssertEqual(history.entries.first?.commandID, prepared.command.identifier)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(accepted?.entities, [expected])
        XCTAssertEqual(accepted?.sections[0]?.state(1, 1, 1), dirt)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        _ = try await document.save()
        let saved = try StructureFormat.read(fixture.file)
        XCTAssertEqual(saved.state(point), dirt)
        let savedRoot = try XCTUnwrap(saved.entities?.first)
        XCTAssertEqual(EntityIdentity(savedRoot), EntityIdentity(expected.data))
        XCTAssertEqual(savedRoot["mod:data"], .long(7))
        editing.undo()
        await editing.waitForAction()
        let undone = try await document.column(point.column)
        XCTAssertEqual(undone?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        XCTAssertTrue(undone?.entities.isEmpty == true)
        editing.redo()
        await editing.waitForAction()
        let restored = try await document.column(point.column)
        XCTAssertEqual(restored?.entities, [expected])
        await editing.finish()
    }

    func testApplyDuringCoalescedPreviewAcceptsTheLatestRequest() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let began = expectation(description: "First brush preview reaches publication")
        let gate = PreparedPreviewGate(began: began)
        defer { Task { await gate.release() } }
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                await gate.show(geometry)
                return nil
            }
        ) { _ in }
        editing.exportMaterials = materials
        editing.replacePreview(
            .edit(RegionEdit(selection: BlockSelection(point, point), state: glass), label: "Old stroke", brush: true), accepting: editing.previewDataInput)
        await fulfillment(of: [began], timeout: 5)
        let next = BlockPosition(x: 2, y: 1, z: 1)
        editing.replacePreview(
            .edit(RegionEdit(selection: BlockSelection(point, next), state: dirt), label: "Latest stroke", brush: true), accepting: editing.previewDataInput)
        let generation = editing.previewGeneration
        editing.apply()
        XCTAssertTrue(editing.busy)
        await gate.release()
        await editing.waitForAction()
        await editing.previewWork.wait()
        let current = try await document.column(point.column)
        let history = await document.history()
        XCTAssertEqual(current?.sections[0]?.state(1, 1, 1), dirt)
        XCTAssertEqual(current?.sections[0]?.state(2, 1, 1), dirt)
        XCTAssertEqual(current?.sections[0]?.state(3, 1, 1).name, "minecraft:stone")
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.label, "Latest stroke")
        XCTAssertGreaterThan(editing.previewGeneration, generation)
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.presentedPreview)
        await editing.finish()
    }

    func testImmediateSubmissionCannotReuseAnUnrelatedVisiblePreview() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        editing.exportMaterials = materials
        editing.replacePreview(.edit(RegionEdit(selection: BlockSelection(point, point), state: glass)), accepting: editing.previewDataInput)
        await editing.previewWork.wait()
        let old = try XCTUnwrap(editing.presentedPreview?.edit)
        let next = BlockPosition(x: 2, y: 1, z: 1)
        editing.submit(.edit(RegionEdit(selection: BlockSelection(next, next), state: dirt)), immediately: true)
        await editing.waitForAction()
        let current = try await document.column(point.column)
        let history = await document.history()
        XCTAssertEqual(current?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        XCTAssertEqual(current?.sections[0]?.state(2, 1, 1), dirt)
        XCTAssertNotEqual(history.entries.first?.commandID, old.command.identifier)
        await editing.finish()
    }

    func testStalePreviewRepreparesAgainstCurrentPagesAndKeepsBothActions() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        editing.exportMaterials = materials
        editing.replacePreview(.edit(RegionEdit(selection: BlockSelection(point, point), state: dirt)), accepting: editing.previewDataInput)
        await editing.previewWork.wait()
        let old = try XCTUnwrap(editing.presentedPreview?.edit)
        let next = BlockPosition(x: 2, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(next, next), with: glass, id: UUID())
        editing.apply()
        await editing.waitForAction()
        let current = try await document.column(point.column)
        let history = await document.history()
        XCTAssertEqual(current?.sections[0]?.state(1, 1, 1), dirt)
        XCTAssertEqual(current?.sections[0]?.state(2, 1, 1), glass)
        XCTAssertEqual(history.entries.count, 2)
        XCTAssertNotEqual(history.entries.last?.commandID, old.command.identifier)
        editing.undo()
        await editing.waitForAction()
        let undone = try await document.column(point.column)
        XCTAssertEqual(undone?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        XCTAssertEqual(undone?.sections[0]?.state(2, 1, 1), glass)
        await editing.finish()
    }

    func testBoundsOnlyPreviewKeepsExactPreparationAndApplyUsesTheShownCommand() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(16, 528, 16))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        editing.exportMaterials = materials
        let bounds = await document.bounds
        let selection = try XCTUnwrap(bounds)
        editing.replacePreview(.edit(RegionEdit(selection: selection, state: dirt)), accepting: editing.previewDataInput)
        await editing.previewWork.wait()
        let prepared = try XCTUnwrap(editing.presentedPreview?.edit)
        XCTAssertEqual(prepared.command.changedBlocks, selection.volume)
        XCTAssertTrue(editing.previewDetail.contains(selection.volume.formatted()), editing.previewDetail)
        XCTAssertTrue(editing.previewDetail.contains("bounds only"), editing.previewDetail)
        let before = await document.status()
        XCTAssertFalse(before.canUndo)
        editing.apply()
        await editing.waitForAction()
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1, editing.statusModel.message)
        XCTAssertEqual(history.entries.first?.changedBlocks, selection.volume, editing.statusModel.message)
        XCTAssertEqual(history.entries.first?.commandID, prepared.command.identifier)
        await editing.finish()
    }
}

private actor PreviewPublicationGate {
    private let entered: XCTestExpectation
    private var pending: CheckedContinuation<Void, Never>?

    init(_ entered: XCTestExpectation) { self.entered = entered }

    func pause() async {
        await withCheckedContinuation {
            pending = $0
            entered.fulfill()
        }
    }

    func release() {
        pending?.resume()
        pending = nil
    }
}

private actor PreparedPreviewGate {
    private let began: XCTestExpectation
    private var blocked = false
    private var released = false
    private var skipping: Int
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var lastChangedCells: Int?
    init(began: XCTestExpectation, skipping: Int = 0) {
        self.began = began
        self.skipping = skipping
    }
    func show(_ geometry: PreviewGeometry?) async {
        guard let geometry else { return }
        lastChangedCells = geometry.changedCells
        if skipping > 0 {
            skipping -= 1
            return
        }
        if !blocked, !released {
            blocked = true
            began.fulfill()
            await withCheckedContinuation { waiter = $0 }
        }
    }
    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
