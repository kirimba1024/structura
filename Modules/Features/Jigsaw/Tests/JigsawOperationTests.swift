import Foundation
import Jigsaw
import JigsawCore
import WorldModel
import XCTest

@MainActor final class JigsawOperationTests: XCTestCase {
    func testRejectedBusySavePublishesItsOwnRefusal() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = JigsawWorkspace()
        try workspace.create(id: "keep:original")
        workspace.createExample(id: "copy:main")
        workspace.save(to: root.appendingPathComponent("rejected.structurajigsaw"))
        let refusal = workspace.error
        await workspace.waitUntilIdle()
        XCTAssertTrue(refusal.contains("current jigsaw operation"), refusal)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertEqual(workspace.project?.id, "copy:main")
    }

    func testCompletedResultsSurviveNewProjectsAndUnrelatedDisplayErrors() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = JigsawWorkspace()
        let failed = workspace.open(root.appendingPathComponent("missing.structurajigsaw"))
        await workspace.waitUntilIdle()
        XCTAssertFalse(workspace.error.isEmpty)
        try workspace.create(id: "new:project")
        XCTAssertTrue(workspace.error.isEmpty)
        await assertFailure(failed)
        let output = root.appendingPathComponent("new.structurajigsaw")
        let saved = workspace.save(to: output)
        await workspace.waitUntilIdle()
        workspace.report(WorldError.invalid("Unrelated field error"))
        try await saved.value
        XCTAssertEqual(try JigsawProjectFiles.read(output).0.id, "new:project")
        XCTAssertFalse(workspace.isDirty)
        XCTAssertEqual(workspace.error, "Unrelated field error")
        await assertFailure(failed)
    }

    func testBusyRequestsCannotBorrowAnAcceptedWritesResultOrCancelIt() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = JigsawWorkspace()
        try workspace.create(id: "saved:project")
        let output = root.appendingPathComponent("accepted.structurajigsaw")
        let accepted = workspace.save(to: output)
        let rejected = [
            workspace.open(root.appendingPathComponent("missing.structurajigsaw")),
            workspace.save(to: root.appendingPathComponent("rejected.structurajigsaw")),
            workspace.export(to: root.appendingPathComponent("rejected-pack")),
            workspace.test(configuration(root))
        ]
        workspace.cancel()
        for operation in rejected { await assertFailure(operation, contains: "current jigsaw operation") }
        let waiter = Task { try await accepted.value }
        waiter.cancel()
        try await waiter.value
        XCTAssertEqual(try JigsawProjectFiles.read(output).0.id, "saved:project")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("rejected.structurajigsaw").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("rejected-pack").path))
        XCTAssertNil(workspace.lastTest)
        XCTAssertFalse(workspace.busy)
        XCTAssertFalse(workspace.writing)
    }

    func testCancellationReturnsToItsCallerAndKeepsThePreviousProject() async throws {
        let workspace = JigsawWorkspace()
        try workspace.create(id: "keep:original")
        let original = workspace.project, identifier = workspace.identifier
        let cancelled = workspace.createExample(id: "discard:copy")
        workspace.cancel()
        do {
            try await cancelled.value
            XCTFail("A cancelled preparation must not succeed")
        } catch is CancellationError {} catch { XCTFail(error.localizedDescription) }
        XCTAssertEqual(workspace.project, original)
        XCTAssertEqual(workspace.identifier, identifier)
        XCTAssertTrue(workspace.error.isEmpty)
        XCTAssertTrue(workspace.message.contains("cancelled"))
        try await workspace.createExample(id: "accepted:copy").value
        XCTAssertEqual(workspace.project?.id, "accepted:copy")
        XCTAssertNotEqual(workspace.identifier, identifier)
    }

    func testPendingFieldsRejectEachRequestWithoutLosingTheInputOrWriting() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = JigsawWorkspace()
        try await workspace.createExample(id: "keep:original").value
        try workspace.readConnector(.init(point: .zero), revision: 1, part: "keep:start")
        workspace.connectorInput?.finalState = "minecraft:stone"
        let original = workspace.project, identifier = workspace.identifier
        let rejected = [
            workspace.createExample(id: "other:copy"),
            workspace.open(root.appendingPathComponent("missing.structurajigsaw")),
            workspace.importPack(root.appendingPathComponent("missing.json")),
            workspace.importMinecraftExample("minecraft:sample", client: root.appendingPathComponent("missing.jar"), name: "Copy"),
            workspace.save(to: root.appendingPathComponent("rejected.structurajigsaw")),
            workspace.export(to: root.appendingPathComponent("rejected-pack")),
            workspace.test(configuration(root))
        ]
        for operation in rejected { await assertFailure(operation, contains: "pending jigsaw fields") }
        XCTAssertEqual(workspace.project, original)
        XCTAssertEqual(workspace.identifier, identifier)
        XCTAssertEqual(workspace.connectorInput?.finalState, "minecraft:stone")
        XCTAssertTrue(workspace.hasPendingInput)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertFalse(workspace.busy)
    }

    func testConflictingSaveKeepsItsFailureAfterSuccessfulSaveToAnotherFile() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = JigsawWorkspace()
        try workspace.create(id: "mine:project")
        let original = root.appendingPathComponent("original.structurajigsaw")
        try await workspace.save(to: original).value
        var project = try XCTUnwrap(workspace.project)
        project.description = "Unsaved changes"
        workspace.update(project, label: "Edit description")
        let external = Data("external replacement".utf8)
        try external.write(to: original)
        let conflicted = workspace.save()
        await assertFailure(conflicted)
        XCTAssertTrue(workspace.isDirty)
        XCTAssertEqual(try Data(contentsOf: original), external)
        let copy = root.appendingPathComponent("copy.structurajigsaw")
        try await workspace.save(to: copy).value
        XCTAssertTrue(workspace.error.isEmpty)
        XCTAssertEqual(try JigsawProjectFiles.read(copy).0.description, "Unsaved changes")
        XCTAssertEqual(try Data(contentsOf: original), external)
        await assertFailure(conflicted)
    }

    private func assertFailure(_ operation: JigsawOperation, contains text: String? = nil, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await operation.value
            XCTFail("The rejected operation must return its own failure", file: file, line: line)
        } catch {
            if let text { XCTAssertTrue(error.localizedDescription.contains(text), error.localizedDescription, file: file, line: line) }
        }
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private func configuration(_ root: URL) -> JigsawRuntimeConfiguration {
        JigsawRuntimeConfiguration(java: root.appendingPathComponent("missing-java"), server: root.appendingPathComponent("missing-server.jar"), eula: root.appendingPathComponent("missing-eula.txt"))
    }
}
