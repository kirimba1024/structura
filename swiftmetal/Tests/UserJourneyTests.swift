import XCTest
@testable import Structura

@MainActor final class UserJourneyTests: XCTestCase {
    func testLatePlacementKeepsNewerCountInputAndStaysInIndividual() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),individual = session.individual
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:diamond",kind: .item,in: session); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        draft.count.edit("7")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Place held before count validation")
        let holding = Task { try await editing.files.run { started.fulfill(); gate.wait(); return true } }
        await fulfillment(of: [started],timeout: 5)
        individual.place(in: session)
        draft.count.edit("9")
        gate.signal(); _ = try await holding.value; await individual.waitUntilIdle()
        XCTAssertEqual(session.toolWorkspace,.individual); XCTAssertNil(editing.preview)
        XCTAssertEqual(draft.count.text,"9")
        XCTAssertEqual(try SNBT.decode(draft.value.text)["Item"]?["count"],.int(1))
        individual.place(in: session); await individual.waitUntilIdle()
        XCTAssertEqual(editing.preview?.placement?.clipboard.entities?.first?["Item"]?["count"],.int(9))
        await session.shutdown()
    }

    func testFirstSaveRollsBackNewFileWhenDestinationHistoryCannotBeWritten() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing),source = try XCTUnwrap(editing.structure)
        let destination = fixture.root.appendingPathComponent("Rejected.nbt"),original = try Data(contentsOf: fixture.file)
        _ = try await editing.document.fill(BlockSelection(.zero,.zero),with: BlockState(name: "minecraft:gold_block",properties: [:]),id: UUID())
        let history = RejectedFirstSaveHistory(file: fixture.root.appendingPathComponent("rejected-history.json"))
        do {
            _ = try await editing.document.save(destination: (DocumentPersistence.newStructure(source,destination),history))
            XCTFail("A failed history write must reject Save")
        } catch { XCTAssertTrue(error.localizedDescription.contains("History write rejected")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(try Data(contentsOf: fixture.file),original)
        let status = await editing.document.status(),location = await editing.document.persistence?.url
        XCTAssertTrue(status.isDirty); XCTAssertTrue(status.canUndo); XCTAssertEqual(location,fixture.file)
        try await editing.saveAccepted(refreshView: false)
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(.zero)?.name,"minecraft:gold_block")
        await fixture.session.shutdown()
    }

    func testEmptyNewStructureCanBeSavedAndExistingHistoryIsProtected() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        fixture.session.workshop.createEmpty(); await fixture.session.workshop.waitUntilReady()
        let session = try XCTUnwrap(fixture.session.workshop.editor),editing = try XCTUnwrap(session.editing)
        let canCloseWithoutDecision = await session.confirmClose()
        XCTAssertFalse(canCloseWithoutDecision)
        let destination = fixture.root.appendingPathComponent("Empty.nbt")
        let history = JournalHistory(world: destination,directory: session.options.draftDirectory)
        _ = try history.write(DocumentArchive(world: destination.path),replacing: nil)
        do { try await editing.saveAccepted(destination: destination); XCTFail("Must preserve another document's history") }
        catch { XCTAssertTrue(error.localizedDescription.contains("already has an editing history")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertNotNil(editing.newStructureDirectory); XCTAssertTrue(editing.hasUnsavedChanges)
        let chosen = fixture.root.appendingPathComponent("New empty.nbt")
        try await editing.saveAccepted(refreshView: false,destination: chosen)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertEqual(try StructureFormat.read(chosen).size,SIMD3(16,16,16))
        XCTAssertFalse(editing.statusModel.canUndo)
        await fixture.session.shutdown()
    }

    func testPlaceUsesPendingCountAndRejectsInvalidTextWithoutLeavingForm() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),individual = session.individual
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:diamond",kind: .item,in: session); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        draft.count.edit("bad")
        individual.place(in: session); await individual.waitUntilIdle()
        XCTAssertEqual(session.toolWorkspace,.individual); XCTAssertNil(editing.preview)
        XCTAssertEqual(draft.count.text,"bad"); XCTAssertTrue(individual.message.contains("1 to 127"))
        draft.count.edit("9")
        individual.place(in: session); await individual.waitUntilIdle()
        XCTAssertNil(session.toolWorkspace)
        XCTAssertEqual(editing.preview?.placement?.clipboard.entities?.first?["Item"]?["count"],.int(9))
        XCTAssertFalse(draft.count.hasChanges)
        editing.apply(); await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        editing.undo(); await editing.waitForAction()
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testCountInputSurvivesTemplateSwitchAndRejectsConflictingRawNBT() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,individual = session.individual
        session.openIndividual(useSelection: false)
        individual.choose("minecraft:diamond",kind: .item,in: session); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        draft.count.edit("9")
        individual.choose("minecraft:stone",kind: .item,in: session); await individual.waitUntilIdle()
        individual.resume(draft,in: session); await individual.waitUntilIdle()
        XCTAssertEqual(try SNBT.decode(draft.value.text)["Item"]?["count"],.int(9))
        draft.count.edit("7")
        draft.value = try draft.value.settingCount(4)
        individual.place(in: session); await individual.waitUntilIdle()
        XCTAssertEqual(session.toolWorkspace,.individual); XCTAssertNil(session.editing?.preview)
        XCTAssertEqual(draft.count.text,"7"); XCTAssertTrue(individual.message.contains("also changed in NBT"))
        draft.count.edit("4")
        individual.place(in: session); await individual.waitUntilIdle()
        XCTAssertEqual(session.editing?.preview?.placement?.clipboard.entities?.first?["Item"]?["count"],.int(4))
        await session.shutdown()
    }

    func testNewStructureFirstSaveRetainsIdentityUndoRedoAndNewFileOnReopen() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.workshop.createEmpty(); await root.workshop.waitUntilReady()
        let session = try XCTUnwrap(root.workshop.editor),editing = try XCTUnwrap(session.editing,session.details),document = editing.document
        let internalFile = try XCTUnwrap(editing.structure?.file),destination = fixture.root.appendingPathComponent("My structure.nbt")
        XCTAssertTrue(editing.hasUnsavedChanges)
        _ = try await document.fill(BlockSelection(.zero,.zero),with: BlockState(name: "minecraft:gold_block",properties: [:]),id: UUID())
        let next = BlockPosition(x: 1,y: 0,z: 0)
        _ = try await document.fill(BlockSelection(next,next),with: BlockState(name: "minecraft:diamond_block",properties: [:]),id: UUID())
        _ = try await document.undo(id: UUID()); await editing.refreshStatus()
        let history = editing.statusModel.history
        try await editing.saveAccepted(refreshView: false,destination: destination)
        XCTAssertTrue(session.editing === editing); XCTAssertTrue(editing.document === document)
        XCTAssertNil(editing.newStructureDirectory); XCTAssertFalse(editing.hasUnsavedChanges)
        let savedLocation = await document.persistence?.url
        XCTAssertEqual(editing.structure?.file,destination); XCTAssertEqual(savedLocation,destination)
        XCTAssertTrue(session.title.contains("My structure.nbt"))
        XCTAssertEqual(editing.statusModel.history.entries.count,history.entries.count)
        XCTAssertTrue(editing.statusModel.canRedo)
        XCTAssertEqual(try StructureFormat.read(destination).state(.zero)?.name,"minecraft:gold_block")
        XCTAssertTrue(try StructureFormat.read(internalFile).state(.zero)?.isAir == true)
        editing.redo(); await editing.waitForAction()
        try await editing.saveAccepted(refreshView: false)
        XCTAssertEqual(try StructureFormat.read(destination).state(next)?.name,"minecraft:diamond_block")
        await root.shutdown()
        let reopened = EditorSession(options: root.options)
        reopened.open(destination); await reopened.waitForOpening()
        let restored = try XCTUnwrap(reopened.editing,reopened.details)
        XCTAssertEqual(restored.statusModel.history.entries.count,2)
        restored.undo(); await restored.waitForAction()
        XCTAssertTrue(restored.statusModel.isDirty)
        let column = try await restored.document.column(.init(x: 0,z: 0))
        XCTAssertTrue(column?.sections[0]?.state(1,0,0).isAir == true)
        await reopened.shutdown()
    }

    func testCancelledAndFailedFirstSaveKeepUntitledStructureAndHistory() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        fixture.session.workshop.createEmpty(); await fixture.session.workshop.waitUntilReady()
        let session = try XCTUnwrap(fixture.session.workshop.editor),editing = try XCTUnwrap(session.editing)
        let original = editing.structure?.file
        _ = try await editing.document.fill(BlockSelection(.zero,.zero),with: BlockState(name: "minecraft:gold_block",properties: [:]),id: UUID())
        await editing.refreshStatus()
        do { try await editing.saveAccepted(); XCTFail("A panel without a window must cancel") }
        catch { XCTAssertTrue(error is CancellationError) }
        let badFile = fixture.file.appendingPathComponent("destination.nbt")
        do { try await editing.saveAccepted(destination: badFile); XCTFail("Cannot save below a file") }
        catch {}
        XCTAssertEqual(editing.structure?.file,original); XCTAssertNotNil(editing.newStructureDirectory)
        XCTAssertTrue(editing.hasUnsavedChanges); XCTAssertTrue(editing.statusModel.canUndo)
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        XCTAssertEqual(try StructureFormat.read(fixture.file).objects.first?.data["CustomChest"],.long(99))
        await fixture.session.shutdown()
    }

    func testSaveOpensPendingDraftsAndReviewReturnsToExactTarget() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let chest = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(chest,extending: false); editing.inspectBlock(reload: false); await editing.waitForAction()
        editing.objectModel.objectNBT = editing.objectModel.objectNBT.replacingOccurrences(of: "99L",with: "101L")
        let pending = try XCTUnwrap(editing.objectModel.drafts.pending.first)
        editing.choose(.zero,extending: false); editing.inspectBlock(reload: false); await editing.waitForAction()
        editing.showVirtual(fixture.value,name: "Inspection copy")
        XCTAssertNotNil(editing.virtualStructure)
        editing.save()
        XCTAssertEqual(session.sheet,.drafts)
        session.reviewNBTDraft(pending); await editing.waitForAction()
        XCTAssertNil(editing.virtualStructure)
        XCTAssertNil(session.sheet); XCTAssertEqual(editing.cornerA,chest)
        XCTAssertEqual(session.dataEditor?.target,.block)
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"],.long(101))
        XCTAssertFalse(editing.objectModel.drafts.discard(NBTDraftSession.Draft(target: pending.target,revision: pending.revision,baseline: pending.baseline,text: pending.text)))
        editing.objectModel.objectNBT = editing.objectModel.objectNBT.replacingOccurrences(of: "101L",with: "102L")
        XCTAssertFalse(editing.objectModel.drafts.discard(pending))
        XCTAssertTrue(editing.objectModel.drafts.discard(try XCTUnwrap(editing.objectModel.drafts.pending.first)))
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"],.long(99))
        await session.shutdown()
    }

    func testPointerToolAlwaysReturnsToSceneAndCursor() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        session.startLooking(); session.openTools(.blocks)
        session.choosePointerTool(.paint)
        XCTAssertEqual(editing.brushModel.pointerTool,.paint)
        XCTAssertNil(session.toolWorkspace); XCTAssertFalse(session.input.prefersLook)
        session.startLooking(); session.choosePointerTool(.erase)
        XCTAssertEqual(editing.brushModel.pointerTool,.erase); XCTAssertFalse(session.input.prefersLook)
        await session.shutdown()
    }
}

private struct RejectedFirstSaveHistory: HistoryStore {
    let file: URL
    func read() throws -> DraftSnapshot? { nil }
    func encode(_ archive: DocumentArchive) throws -> Data { try JSONEncoder().encode(archive) }
    func write(_ archive: DocumentArchive,replacing expected: Data?) throws -> Data { throw WorldError.invalid("History write rejected") }
    func write(_ data: Data,replacing expected: Data?) throws -> Data { throw WorldError.invalid("History write rejected") }
    func preserve() throws -> String? { nil }
}
