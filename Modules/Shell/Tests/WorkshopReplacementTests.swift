import Editing
import Assets
import Voxel
import Meshing
import WorldModel
import Formats
import Document
import XCTest
import AppKit
import Darwin
@testable import Shell

@MainActor final class WorkshopReplacementTests: XCTestCase {
    func testFailedOpeningKeepsTheExistingDraftWithoutAskingToDiscardIt() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        fixture.response = .alertSecondButtonReturn
        let original = try Data(contentsOf: fixture.draftFile)
        let invalid = fixture.root.appendingPathComponent("broken.nbt")
        try Data([0,1,2,3]).write(to: invalid)
        do {
            try await fixture.session.workshop.openForPlacement(invalid)
            XCTFail("An unreadable successor must report its failure")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertEqual(fixture.confirmations,0)
        try await fixture.assertRetained()
        XCTAssertEqual(try Data(contentsOf: fixture.draftFile),original)
        await fixture.session.shutdown()
    }

    func testFailedCreationKeepsTheExistingDraftBeforeAnyDiscardConfirmation() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        fixture.response = .alertSecondButtonReturn
        let blocker = fixture.root.appendingPathComponent("not-a-directory")
        try Data([0]).write(to: blocker)
        let destination = blocker.appendingPathComponent("replacement.nbt")
        do {
            try await fixture.session.workshop.create(fixture.value,to: destination)
            XCTFail("A failed write must reject the replacement")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertEqual(fixture.confirmations,0)
        try await fixture.assertRetained()
        await fixture.session.shutdown()
    }

    func testCancelConfirmationRetiresOnlyThePreparedSuccessor() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        var candidate: DocumentSession?
        fixture.present = { [weak fixture] completion in
            candidate = fixture?.session.workshop.opening
            XCTAssertNotNil(candidate?.editing)
            XCTAssertTrue(fixture?.session.workshop.editor === fixture?.previous)
            completion(.cancel)
        }
        try await fixture.session.workshop.openForPlacement(fixture.parentFile)
        XCTAssertEqual(fixture.confirmations,1)
        XCTAssertTrue(try XCTUnwrap(candidate).closing)
        try await fixture.assertRetained()
        await fixture.session.shutdown()
    }

    func testTaskCancellationCannotAcceptALateDiscardConfirmation() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let shown = expectation(description: "Prepared successor awaits confirmation")
        var completion: WindowDialogs.Completion?
        var candidate: DocumentSession?
        fixture.present = { [weak fixture] callback in
            candidate = fixture?.session.workshop.opening
            completion = callback
            shown.fulfill()
        }
        let replacement = Task { try await fixture.session.workshop.openForPlacement(fixture.parentFile) }
        await fulfillment(of: [shown],timeout: 5)
        XCTAssertNotNil(candidate?.editing)
        replacement.cancel()
        try await replacement.value
        completion?(.alertSecondButtonReturn)
        XCTAssertTrue(try XCTUnwrap(candidate).closing)
        try await fixture.assertRetained()
        await fixture.session.shutdown()
    }

    func testCancelOpeningKeepsTheExistingSceneAndRejectsLateCompletion() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let gate = try fixture.gatedReplacement()
        defer { gate.release() }
        let replacement = Task { try await fixture.session.workshop.openForPlacement(gate.file) }
        defer { replacement.cancel() }
        let candidate = try await fixture.waitForCandidate()
        try await gate.waitForReader()
        XCTAssertTrue(fixture.session.workshop.editor === fixture.previous)
        candidate.cancelOpening()
        try await replacement.value
        gate.release()
        await candidate.waitForOpening()
        XCTAssertTrue(candidate.closing)
        XCTAssertEqual(fixture.confirmations,0)
        try await fixture.assertRetained()
        await fixture.session.shutdown()
    }

    func testParentShutdownCancelsThePreparedSuccessorWithoutInstallingIt() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let gate = try fixture.gatedReplacement()
        defer { gate.release() }
        let replacement = Task { try await fixture.session.workshop.openForPlacement(gate.file) }
        defer { replacement.cancel() }
        let candidate = try await fixture.waitForCandidate()
        try await gate.waitForReader()
        await fixture.session.shutdown()
        try await replacement.value
        gate.release()
        XCTAssertTrue(fixture.session.workshop.editor === fixture.previous)
        XCTAssertTrue(fixture.previous.closing)
        XCTAssertTrue(candidate.closing)
        XCTAssertNil(fixture.session.workshop.opening)
        XCTAssertFalse(fixture.session.workshop.busy)
    }

    func testReturningToTheParentDuringOpeningCannotReopenTheWorkshopLater() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let gate = try fixture.gatedReplacement()
        defer { gate.release() }
        let replacement = Task { try await fixture.session.workshop.openForPlacement(gate.file) }
        defer { replacement.cancel() }
        let candidate = try await fixture.waitForCandidate()
        try await gate.waitForReader()
        XCTAssertTrue(fixture.session.returnToParentWorkspace())
        try await replacement.value
        gate.release()
        XCTAssertTrue(candidate.closing)
        XCTAssertEqual(fixture.confirmations,0)
        try await fixture.assertRetained(active: false)
        await fixture.session.shutdown()
    }

    func testReturningToTheParentRejectsALateDiscardForThePreparedSuccessor() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let shown = expectation(description: "Prepared successor awaits confirmation")
        var completion: WindowDialogs.Completion?
        fixture.present = { callback in completion = callback; shown.fulfill() }
        let replacement = Task { try await fixture.session.workshop.openForPlacement(fixture.parentFile) }
        defer { replacement.cancel() }
        await fulfillment(of: [shown],timeout: 5)
        let candidate = try XCTUnwrap(fixture.session.workshop.opening)
        XCTAssertNotNil(candidate.editing)
        XCTAssertNil(candidate.openingStage)
        XCTAssertTrue(fixture.session.returnToParentWorkspace())
        try await replacement.value
        completion?(.alertSecondButtonReturn)
        XCTAssertTrue(candidate.closing)
        try await fixture.assertRetained(active: false)
        await fixture.session.shutdown()
    }

    func testNewVirtualStructureRetainsThePreviousDraftWithoutAClosingPrompt() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let parent = try XCTUnwrap(fixture.session.editing)
        fixture.present = { [weak fixture] completion in
            XCTAssertNotNil(fixture?.session.workshop.opening?.editing)
            XCTAssertTrue(fixture?.session.workshop.editor === fixture?.previous)
            XCTAssertFalse(fixture?.previous.closing ?? true)
            completion(.alertSecondButtonReturn)
        }
        let destination = fixture.root.appendingPathComponent("new-draft.nbt")
        try await fixture.session.workshop.create(fixture.value,to: destination,newStructure: true)
        let successor = try XCTUnwrap(fixture.session.workshop.editor)
        XCTAssertFalse(successor === fixture.previous)
        XCTAssertNotNil(successor.editing)
        XCTAssertFalse(successor.closing)
        XCTAssertFalse(fixture.previous.closing)
        XCTAssertEqual(fixture.confirmations,0)
        XCTAssertTrue(fixture.session.workshop.retainedEditors.contains { $0 === fixture.previous })
        let previousRevision = await fixture.previous.editing?.document.revision
        fixture.session.workshop.resume(fixture.previous)
        XCTAssertTrue(fixture.session.workshop.editor === fixture.previous)
        XCTAssertTrue(fixture.session.workshop.retainedEditors.contains { $0 === successor })
        let restoredRevision = await fixture.previous.editing?.document.revision
        XCTAssertEqual(restoredRevision,previousRevision)
        fixture.session.workshop.resume(successor)
        XCTAssertTrue(fixture.session.editing === parent)
        XCTAssertTrue(fixture.session.workshop.active)
        XCTAssertNil(fixture.session.workshop.opening)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        await fixture.session.shutdown()
    }
}

@MainActor private final class WorkshopReplacementFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("workshop-replacement-"+UUID().uuidString)
    let value = BlockClipboard(dataVersion: 3955,size: SIMD3(2,2,2),palette: [BlockState(name: "minecraft:stone",properties: [:])],indices: Array(repeating: 0,count: 8),objects: [])
    let session: DocumentSession
    var previous: DocumentSession!
    var response = NSApplication.ModalResponse.cancel
    var present: ((@escaping WindowDialogs.Completion) -> Void)?
    var confirmations = 0
    var parentFile: URL { root.appendingPathComponent("parent.nbt") }
    var draftFile: URL { root.appendingPathComponent("draft.nbt") }
    let selection = BlockSelection(.zero,.zero)

    init() throws {
        try FileManager.default.createDirectory(at: root,withIntermediateDirectories: true)
        session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",root.appendingPathComponent("logs").path]))
        try StructureFormat.write(value,to: parentFile)
        try StructureFormat.write(value,to: draftFile)
    }

    func open() async throws {
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: Array(repeating: 255,count: 1024))],layers: ["stone":0])
        session.open(parentFile,preparedMaterials: materials)
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing,session.details)
        let dialogs = WindowDialogs { [weak self] _,completion in
            guard let self else { completion(.cancel); return }
            confirmations += 1
            if let present { present(completion) }
            else { completion(response) }
        }
        let child = DocumentSession(options: session.options,dialogs: dialogs,application: session.application)
        child.open(draftFile,preparedMaterials: materials)
        await child.waitForOpening()
        let editing = try XCTUnwrap(child.editing,child.details)
        previous = child
        session.workshopDocument = child
        session.workshop.active = true
        _ = try await editing.document.fill(selection,with: BlockState(name: "minecraft:gold_block",properties: [:]),id: UUID())
        await editing.refreshStatus()
        editing.select(selection)
        await editing.waitForSelection()
        editing.preview = try .edit(RegionEdit(selection: selection,state: .air),label: "Retained preview")
        child.camera.position = SIMD3(20,30,40)
    }

    func assertRetained(active: Bool = true,file: StaticString = #filePath,line: UInt = #line) async throws {
        XCTAssertTrue(session.workshop.editor === previous,file: file,line: line)
        XCTAssertEqual(session.workshop.active,active,file: file,line: line)
        XCTAssertFalse(previous.closing,file: file,line: line)
        XCTAssertNil(session.workshop.opening,file: file,line: line)
        XCTAssertFalse(session.workshop.busy,file: file,line: line)
        let editing = try XCTUnwrap(previous.editing,file: file,line: line)
        let state = await editing.document.status()
        XCTAssertTrue(state.isDirty,file: file,line: line)
        XCTAssertTrue(state.canUndo,file: file,line: line)
        XCTAssertEqual(state.revision,1,file: file,line: line)
        XCTAssertEqual(editing.preview?.label,"Retained preview",file: file,line: line)
        XCTAssertEqual(editing.selection,selection,file: file,line: line)
        XCTAssertEqual(previous.camera.position,SIMD3(20,30,40),file: file,line: line)
    }

    func gatedReplacement() throws -> WorkshopReadGate {
        try WorkshopReadGate(file: root.appendingPathComponent("pending.nbt"),data: Data(contentsOf: parentFile))
    }

    func waitForCandidate() async throws -> DocumentSession {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while session.workshop.opening == nil,ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
        return try XCTUnwrap(session.workshop.opening)
    }

    func remove() { present = nil; try? FileManager.default.removeItem(at: root) }
}

@MainActor private final class WorkshopReadGate {
    let file: URL
    private let data: Data
    private var descriptor: Int32?

    init(file: URL,data: Data) throws {
        self.file = file; self.data = data
        guard mkfifo(file.path,0o600) == 0 else { throw NSError(domain: NSPOSIXErrorDomain,code: Int(errno)) }
    }

    func waitForReader() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            let writer = Darwin.open(file.path,O_WRONLY | O_NONBLOCK)
            if writer >= 0 { descriptor = writer; return }
            guard errno == ENXIO else { throw NSError(domain: NSPOSIXErrorDomain,code: Int(errno)) }
            try await Task.sleep(for: .milliseconds(1))
        }
        throw WorldError.invalid("The structure reader did not start")
    }

    func release() {
        guard let descriptor else { return }
        self.descriptor = nil
        defer { Darwin.close(descriptor) }
        let written = data.withUnsafeBytes { Darwin.write(descriptor,$0.baseAddress,$0.count) }
        XCTAssertEqual(written,data.count)
    }
}
