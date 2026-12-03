import AppKit
import Assets
import Concurrency
import Document
import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorkshopReplacementTests: XCTestCase {
    func testRejectedPlaceKeepsIsolateAndSourceTool() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let file = fixture.root.appendingPathComponent("wide.nbt")
        let stone = try XCTUnwrap(fixture.value.state(.zero))
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(129, 1, 129), palette: [stone], indices: Array(repeating: 0, count: 129 * 129), objects: [])
        try StructureFormat.write(value, to: file)
        try await session.workshop.openForEditing(file)
        let child = try XCTUnwrap(session.workshop.activeEditor)
        child.choosePointerTool(.erase)
        XCTAssertNil(session.workshop.placeInDocumentUnavailable)
        do {
            try await session.workshop.placeInDocument()
            XCTFail("The structure cannot fit within 64 chunk columns")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("81 chunk columns"), error.localizedDescription)
        }
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertEqual(child.selectedPointerTool, .erase)
        XCTAssertFalse(try XCTUnwrap(session.editing).isStamping)
        await session.shutdown()
    }

    func testFailedOpeningKeepsTheExistingDraftWithoutAskingToDiscardIt() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        fixture.response = .alertSecondButtonReturn
        let original = try Data(contentsOf: fixture.draftFile)
        let invalid = fixture.root.appendingPathComponent("broken.nbt")
        try Data([0, 1, 2, 3]).write(to: invalid)
        do {
            try await fixture.session.workshop.openForEditing(invalid)
            XCTFail("An unreadable successor must report its failure")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertEqual(fixture.confirmations, 0)
        try await fixture.assertRetained()
        XCTAssertEqual(try Data(contentsOf: fixture.draftFile), original)
        await fixture.session.shutdown()
    }

    func testFailedCreationKeepsTheExistingDraftBeforeAnyDiscardConfirmation() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        fixture.response = .alertSecondButtonReturn
        let destination = fixture.root.appendingPathComponent("replacement.nbt")
        let invalid = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 2, 2), palette: [], indices: Array(repeating: 0, count: 8), objects: [])
        do {
            try await fixture.session.workshop.create(invalid, to: destination)
            XCTFail("Invalid structure data must reject the replacement")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertEqual(fixture.confirmations, 0)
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
        try await fixture.session.workshop.openForEditing(fixture.parentFile)
        XCTAssertEqual(fixture.confirmations, 1)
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
        let replacement = Task { try await fixture.session.workshop.openForEditing(fixture.parentFile) }
        await fulfillment(of: [shown], timeout: 5)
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
        let gate = try await fixture.gatedReplacement()
        defer { gate.release() }
        let replacement = Task { try await fixture.session.workshop.openForEditing(gate.file, using: gate.setup) }
        defer { replacement.cancel() }
        let candidate = try await fixture.waitForCandidate()
        try await gate.waitForReader()
        XCTAssertTrue(fixture.session.workshop.editor === fixture.previous)
        candidate.cancelOpening()
        try await replacement.value
        try await gate.finish()
        await candidate.waitForOpening()
        XCTAssertTrue(candidate.closing)
        XCTAssertEqual(fixture.confirmations, 0)
        try await fixture.assertRetained()
        await fixture.session.shutdown()
    }

    func testParentShutdownCancelsThePreparedSuccessorWithoutInstallingIt() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let gate = try await fixture.gatedReplacement()
        defer { gate.release() }
        let replacement = Task { try await fixture.session.workshop.openForEditing(gate.file, using: gate.setup) }
        defer { replacement.cancel() }
        let candidate = try await fixture.waitForCandidate()
        try await gate.waitForReader()
        await fixture.session.shutdown()
        try await replacement.value
        try await gate.finish()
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
        let gate = try await fixture.gatedReplacement()
        defer { gate.release() }
        let replacement = Task { try await fixture.session.workshop.openForEditing(gate.file, using: gate.setup) }
        defer { replacement.cancel() }
        let candidate = try await fixture.waitForCandidate()
        try await gate.waitForReader()
        fixture.previous.showWorld()
        XCTAssertNil(fixture.session.workshop.opening)
        guard fixture.session.workshop.opening == nil else { return }
        try await replacement.value
        try await gate.finish()
        XCTAssertTrue(candidate.closing)
        XCTAssertEqual(fixture.confirmations, 0)
        try await fixture.assertRetained(active: false)
        await fixture.session.shutdown()
    }

    func testReturningToTheParentRejectsALateDiscardForThePreparedSuccessor() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let shown = expectation(description: "Prepared successor awaits confirmation")
        var completion: WindowDialogs.Completion?
        fixture.present = { callback in
            completion = callback
            shown.fulfill()
        }
        let replacement = Task { try await fixture.session.workshop.openForEditing(fixture.parentFile) }
        defer { replacement.cancel() }
        await fulfillment(of: [shown], timeout: 5)
        let candidate = try XCTUnwrap(fixture.session.workshop.opening)
        XCTAssertNotNil(candidate.editing)
        XCTAssertNil(candidate.openingStage)
        fixture.previous.showWorld()
        XCTAssertNil(fixture.session.workshop.opening)
        XCTAssertFalse(fixture.session.workshop.active)
        guard fixture.session.workshop.opening == nil else { return }
        try await replacement.value
        completion?(.alertSecondButtonReturn)
        XCTAssertTrue(candidate.closing)
        try await fixture.assertRetained(active: false)
        await fixture.session.shutdown()
    }

    func testNewStructureResolvesThePreviousOwnerAndDoesNotRetainIt() async throws {
        let fixture = try WorkshopReplacementFixture()
        defer { fixture.remove() }
        try await fixture.open()
        let previous = fixture.previous
        let destination = fixture.root.appendingPathComponent("new-structure.nbt")
        try await fixture.session.workshop.create(fixture.value, to: destination)
        XCTAssertTrue(fixture.session.workshop.editor === previous)
        XCTAssertFalse(previous!.closing)
        XCTAssertEqual(fixture.confirmations, 1)
        fixture.response = .alertSecondButtonReturn
        try await fixture.session.workshop.create(fixture.value, to: destination)
        let successor = try XCTUnwrap(fixture.session.workshop.editor)
        XCTAssertFalse(successor === previous)
        XCTAssertNotNil(successor.editing)
        XCTAssertTrue(previous!.closing)
        XCTAssertEqual(fixture.confirmations, 2)
        XCTAssertEqual(fixture.session.workshop.documents.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        await fixture.session.shutdown()
    }
}

@MainActor private final class WorkshopReplacementFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("workshop-replacement-" + UUID().uuidString)
    let value = BlockClipboard(
        dataVersion: 3955, size: SIMD3(2, 2, 2), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 8),
        objects: [])
    let session: DocumentSession
    var previous: DocumentSession!
    var response = NSApplication.ModalResponse.cancel
    var present: ((@escaping WindowDialogs.Completion) -> Void)?
    var confirmations = 0
    var parentFile: URL { root.appendingPathComponent("parent.nbt") }
    var draftFile: URL { root.appendingPathComponent("draft.nbt") }
    let selection = BlockSelection(.zero, .zero)

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", root.appendingPathComponent("logs").path]))
        try StructureFormat.write(value, to: parentFile)
        try StructureFormat.write(value, to: draftFile)
    }

    func open() async throws {
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(parentFile, preparedMaterials: materials)
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        let dialogs = WindowDialogs { [weak self] _, completion in
            guard let self else {
                completion(.cancel)
                return
            }
            confirmations += 1
            if let present { present(completion) } else { completion(response) }
        }
        let child = DocumentSession(options: session.options, dialogs: dialogs, application: session.application, role: .isolate)
        child.open(draftFile, preparedMaterials: materials)
        await child.waitForOpening()
        let editing = try XCTUnwrap(child.editing, child.details)
        previous = child
        session.isolatedDocument = child
        session.workshop.resume(child)
        _ = try await editing.document.fill(selection, with: BlockState(name: "minecraft:gold_block", properties: [:]), id: UUID())
        await editing.refreshStatus()
        editing.select(selection)
        await editing.waitForSelection()
        editing.replacePreview(try .edit(RegionEdit(selection: selection, state: .air), label: "Retained preview"), accepting: editing.previewDataInput)
        child.camera.position = SIMD3(20, 30, 40)
    }

    func assertRetained(active: Bool = true, file: StaticString = #filePath, line: UInt = #line) async throws {
        XCTAssertTrue(session.workshop.editor === previous, file: file, line: line)
        XCTAssertEqual(session.workshop.active, active, file: file, line: line)
        XCTAssertFalse(previous.closing, file: file, line: line)
        XCTAssertNil(session.workshop.opening, file: file, line: line)
        XCTAssertFalse(session.workshop.busy, file: file, line: line)
        let editing = try XCTUnwrap(previous.editing, file: file, line: line)
        let state = await editing.document.status()
        XCTAssertTrue(state.isDirty, file: file, line: line)
        XCTAssertTrue(state.canUndo, file: file, line: line)
        XCTAssertEqual(state.revision, 1, file: file, line: line)
        XCTAssertEqual(editing.preview?.label, "Retained preview", file: file, line: line)
        XCTAssertEqual(editing.selection, selection, file: file, line: line)
        XCTAssertEqual(previous.camera.position, SIMD3(20, 30, 40), file: file, line: line)
    }

    func gatedReplacement() async throws -> WorkshopReadGate {
        try await WorkshopReadGate(file: root.appendingPathComponent("pending.nbt"), data: Data(contentsOf: parentFile))
    }

    func waitForCandidate() async throws -> DocumentSession {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while session.workshop.opening == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
        return try XCTUnwrap(session.workshop.opening)
    }

    func remove() {
        present = nil
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor private final class WorkshopReadGate {
    let file: URL
    let setup: WorkPool
    private let held: DispatchSemaphore
    private let blocking: Task<Void, Error>
    private var released = false

    init(file: URL, data: Data) async throws {
        self.file = file
        try data.write(to: file)
        let setup = WorkPool(name: "Workshop replacement setup", count: 1)
        let held = DispatchSemaphore(value: 0)
        self.setup = setup
        self.held = held
        blocking = Task { try await setup.run { held.wait() } }
        do { try await waitForWork(1) } catch {
            release()
            try await blocking.value
            throw error
        }
    }

    func waitForReader() async throws { try await waitForWork(2) }

    private func waitForWork(_ count: Int) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while setup.outstanding < count {
            guard ContinuousClock.now < deadline else { throw WorldError.invalid("The structure opening was not queued") }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    func release() {
        guard !released else { return }
        released = true
        held.signal()
    }

    func finish() async throws {
        release()
        try await blocking.value
    }
}
