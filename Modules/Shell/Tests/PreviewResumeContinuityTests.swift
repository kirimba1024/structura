import Assets
import Document
import Formats
import Meshing
import Synchronization
import Voxel
import WorldModel
import XCTest

@testable import Editing
@testable import Shell

@MainActor final class PreviewResumeContinuityTests: XCTestCase {
    private let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])

    func testExitCancelAndSaveFilesResumeTheInactivePreviewOnEitherReturnPath() async throws {
        for saveFiles in [false, true] {
            for preservingWorkspace in [false, true] {
                let fixture = try EditorFeedbackFixture()
                defer { fixture.remove() }
                await fixture.open()
                let session = fixture.session
                let editing = try XCTUnwrap(session.editing)
                let file = fixture.root.appendingPathComponent("room.nbt")
                try StructureFormat.write(fixture.value, to: file)
                try await session.workshop.openForEditing(file)
                await session.workshop.waitUntilReady()
                let room = try XCTUnwrap(session.workshop.activeEditor)
                do {
                    XCTAssertTrue(room.isIsolatedWorkspace)
                    XCTAssertTrue(session.workshop.returnToDocument() === session)
                    session.startSelecting()
                    let point = BlockPosition(x: 1, y: 0, z: 1)
                    let selection = BlockSelection(point, point)
                    editing.select(selection)
                    let original = try Data(contentsOf: fixture.file)
                    editing.replacePreview(.edit(RegionEdit(selection: selection, state: dirt), label: "Shown"), accepting: nil)
                    await editing.previewWork.wait()
                    XCTAssertNotNil(editing.presentedPreview?.render)
                    editing.replacePreview(.edit(RegionEdit(selection: selection, state: glass), label: "Current"), accepting: nil)
                    session.showIsolate()
                    XCTAssertTrue(session.workshop.activeEditor === room)
                    session.exit.request()
                    let interrupted = editing.previewGeneration
                    XCTAssertFalse(editing.previewWork.running)
                    XCTAssertTrue(editing.replacingPresentedPreview)
                    XCTAssertFalse(editing.canApplyPreview)
                    if saveFiles {
                        session.exit.saveFiles()
                        await session.exit.waitForSaving()
                        XCTAssertEqual(session.exit.error, "")
                    }
                    session.exit.continueEditing()
                    XCTAssertEqual(editing.previewGeneration, interrupted)
                    XCTAssertFalse(editing.previewWork.running)
                    if preservingWorkspace {
                        session.workshop.resume(session, preservingWorkspace: true)
                    } else {
                        XCTAssertTrue(session.workshop.returnToDocument() === session)
                    }
                    XCTAssertTrue(editing.previewWork.running)
                    XCTAssertFalse(EditorCommand.apply.enabled(in: session))
                    EditorCommand.apply.perform(in: session)
                    await editing.waitForAction()
                    let before = try await editing.document.column(point.column)
                    XCTAssertEqual(before?.sections[0]?.state(1, 0, 1).name, "minecraft:stone")
                    await editing.previewWork.wait()
                    XCTAssertEqual(editing.presentedPreview?.proposal.label, "Current")
                    XCTAssertEqual(editing.presentedPreview?.generation, editing.previewGeneration)
                    XCTAssertNotNil(editing.presentedPreview?.render)
                    let command = try XCTUnwrap(editing.presentedPreview?.edit?.identifier)
                    let ready = editing.previewGeneration
                    session.exit.request()
                    session.exit.continueEditing()
                    XCTAssertEqual(editing.previewGeneration, ready)
                    XCTAssertEqual(editing.presentedPreview?.edit?.identifier, command)
                    XCTAssertFalse(editing.previewWork.running)
                    XCTAssertTrue(EditorCommand.apply.enabled(in: session))
                    EditorCommand.apply.perform(in: session)
                    await editing.waitForAction()
                    let after = try await editing.document.column(point.column)
                    let history = await editing.document.history()
                    XCTAssertEqual(after?.sections[0]?.state(1, 0, 1), glass)
                    XCTAssertEqual(history.entries.last?.commandID, command)
                    XCTAssertEqual(try Data(contentsOf: fixture.file), original)
                } catch {
                    await room.shutdown()
                    await session.shutdown()
                    throw error
                }
                await room.shutdown()
                await session.shutdown()
            }
        }
    }

    func testInterruptedFirstOrReplacementPreviewRejectsDirectApplyAndLatePublication() async throws {
        for hasPrevious in [false, true] {
            let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
            defer { fixture.remove() }
            let document = try await fixture.document()
            let began = expectation(description: "Preview reached the suspended publication")
            let gate = InterruptedPreviewGate(began: began, blockingCall: hasPrevious ? 2 : 1)
            let editing = EditingSession(
                document: document,
                showPreview: { geometry in
                    if geometry != nil { await gate.show() }
                    return nil
                }
            ) { _ in }
            editing.exportMaterials = MaterialLibrary(textures: [], layers: ["stone": 0, "dirt": 1, "glass": 2])
            do {
                let point = BlockPosition(x: 1, y: 1, z: 1)
                let selection = BlockSelection(point, point)
                if hasPrevious {
                    editing.replacePreview(.edit(RegionEdit(selection: selection, state: dirt), label: "Previous"), accepting: nil)
                    await editing.previewWork.wait()
                }
                editing.replacePreview(.edit(RegionEdit(selection: selection, state: glass), label: "Current"), accepting: nil)
                await fulfillment(of: [began], timeout: 5)
                let late = editing.previewWork.task
                editing.pauseBackgroundWork()
                XCTAssertFalse(editing.previewWork.running)
                XCTAssertFalse(editing.canApplyPreview)
                XCTAssertFalse(EditorCommand.apply.enabled(in: editing))
                editing.apply()
                XCTAssertFalse(editing.submitPreview(immediately: true))
                XCTAssertFalse(editing.busy)
                let before = try await document.column(point.column)
                let untouched = await document.history()
                XCTAssertEqual(before?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
                XCTAssertTrue(untouched.entries.isEmpty)
                editing.resumePreviewPreparation()
                await editing.previewWork.wait()
                let command = try XCTUnwrap(editing.presentedPreview?.edit?.identifier)
                let generation = editing.previewGeneration
                XCTAssertEqual(editing.presentedPreview?.proposal.label, "Current")
                XCTAssertTrue(editing.canApplyPreview)
                await gate.release()
                await late?.value
                XCTAssertEqual(editing.presentedPreview?.edit?.identifier, command)
                XCTAssertEqual(editing.presentedPreview?.generation, generation)
                editing.apply()
                await editing.waitForAction()
                let after = try await document.column(point.column)
                let accepted = await document.history()
                XCTAssertEqual(after?.sections[0]?.state(1, 1, 1), glass)
                XCTAssertEqual(accepted.entries.last?.commandID, command)
            } catch {
                await gate.release()
                await editing.finish()
                throw error
            }
            await gate.release()
            await editing.finish()
        }
    }

    func testReadyPreviewSurvivesPauseAndRepeatedResumeWithoutPreparingAgain() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
        defer { fixture.remove() }
        let editing = EditingSession(document: try await fixture.document()) { _ in }
        do {
            let point = BlockPosition(x: 1, y: 1, z: 1)
            editing.replacePreview(.edit(RegionEdit(selection: BlockSelection(point, point), state: dirt)), accepting: nil)
            await editing.previewWork.wait()
            let command = try XCTUnwrap(editing.presentedPreview?.edit?.identifier)
            let generation = editing.previewGeneration
            editing.pauseBackgroundWork()
            for _ in 0..<10 { editing.resumePreviewPreparation() }
            XCTAssertFalse(editing.previewWork.running)
            XCTAssertEqual(editing.previewGeneration, generation)
            XCTAssertEqual(editing.presentedPreview?.edit?.identifier, command)
            XCTAssertTrue(editing.canApplyPreview)
        } catch {
            await editing.finish()
            throw error
        }
        await editing.finish()
    }

    func testFailedPreviewCannotBeSubmittedByAReleaseAndExplicitPreparationCanRecover() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(repeating: 16))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let available = Mutex(false)
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                guard geometry != nil else { return nil }
                guard available.withLock({ $0 }) else { throw WorldError.invalid("Preview upload failed") }
                return nil
            }
        ) { _ in }
        editing.exportMaterials = MaterialLibrary(textures: [], layers: ["stone": 0, "glass": 1])
        do {
            let point = BlockPosition(x: 1, y: 1, z: 1)
            editing.replacePreview(.edit(RegionEdit(selection: BlockSelection(point, point), state: glass)), accepting: nil)
            await editing.previewWork.wait()
            let failed = try XCTUnwrap(editing.presentedPreview?.edit?.identifier)
            let generation = editing.previewGeneration
            XCTAssertEqual(editing.previewFailure, "Preview upload failed")
            XCTAssertFalse(editing.canApplyPreview)
            XCTAssertFalse(editing.submitPreview(immediately: true))
            XCTAssertFalse(editing.submitPreview(immediately: false))
            editing.resumePreviewPreparation()
            XCTAssertEqual(editing.previewGeneration, generation)
            XCTAssertEqual(editing.presentedPreview?.edit?.identifier, failed)
            XCTAssertFalse(editing.previewWork.running)
            let untouched = await document.history()
            let before = try await document.column(point.column)
            XCTAssertTrue(untouched.entries.isEmpty)
            XCTAssertEqual(before?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
            available.withLock { $0 = true }
            editing.updatePreviewGeometry()
            await editing.previewWork.wait()
            let ready = try XCTUnwrap(editing.presentedPreview?.edit?.identifier)
            XCTAssertNil(editing.previewFailure)
            XCTAssertTrue(editing.submitPreview(immediately: true))
            await editing.waitForAction()
            let accepted = await document.history()
            let after = try await document.column(point.column)
            XCTAssertEqual(accepted.entries.last?.commandID, ready)
            XCTAssertEqual(after?.sections[0]?.state(1, 1, 1), glass)
        } catch {
            await editing.finish()
            throw error
        }
        await editing.finish()
    }

    func testBoundsOnlyProposalsPublishTheirOwnGenerationAndClearThePreviousBody() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        do {
            let editing = try XCTUnwrap(session.editing)
            let original = try Data(contentsOf: fixture.file)
            let point = BlockPosition(x: 1, y: 0, z: 1)
            let selection = BlockSelection(point, point)
            let bounds = BlockSelection(.zero, .init(x: 32, y: 7, z: 7))
            for proposal in [EditProposal.createColumns(bounds)] {
                editing.replacePreview(.edit(RegionEdit(selection: selection, state: dirt), label: "Previous body"), accepting: nil)
                await editing.previewWork.wait()
                XCTAssertNotNil(editing.presentedPreview?.render)
                editing.replacePreview(proposal, accepting: nil)
                await editing.previewWork.wait()
                XCTAssertEqual(editing.presentedPreview?.proposal.label, proposal.label)
                XCTAssertEqual(editing.presentedPreview?.proposal.extent, bounds)
                XCTAssertEqual(editing.presentedPreview?.generation, editing.previewGeneration)
                XCTAssertNil(editing.presentedPreview?.render)
                XCTAssertFalse(editing.replacingPresentedPreview)
                XCTAssertTrue(editing.canApplyPreview)
                let generation = editing.previewGeneration
                editing.pauseBackgroundWork()
                editing.resumePreviewPreparation()
                XCTAssertEqual(editing.previewGeneration, generation)
                XCTAssertFalse(editing.previewWork.running)
            }
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        } catch {
            await session.shutdown()
            throw error
        }
        await session.shutdown()
    }
}

private actor InterruptedPreviewGate {
    private let began: XCTestExpectation
    private let blockingCall: Int
    private var calls = 0
    private var waiting: CheckedContinuation<Void, Never>?

    init(began: XCTestExpectation, blockingCall: Int) {
        self.began = began
        self.blockingCall = blockingCall
    }

    func show() async {
        calls += 1
        guard calls == blockingCall else { return }
        await withCheckedContinuation {
            waiting = $0
            began.fulfill()
        }
    }

    func release() {
        waiting?.resume()
        waiting = nil
    }
}
