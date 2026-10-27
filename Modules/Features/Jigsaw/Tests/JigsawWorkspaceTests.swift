import Foundation
import Jigsaw
import JigsawCore
import WorldModel
import XCTest

@MainActor final class JigsawWorkspaceTests: XCTestCase {
    func testProjectHistorySaveAndReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = JigsawWorkspace()
        try workspace.create(id: "demo:main")
        XCTAssertTrue(workspace.isDirty)
        var project = try XCTUnwrap(workspace.project)
        project.description = "Updated"
        workspace.update(project, label: "Edit project")
        workspace.undo()
        XCTAssertNotEqual(workspace.project?.description, "Updated")
        workspace.redo()
        XCTAssertEqual(workspace.project?.description, "Updated")
        let path = root.appendingPathComponent("test.structurajigsaw")
        workspace.save(to: path)
        await workspace.waitUntilIdle()
        XCTAssertEqual(workspace.error, "")
        XCTAssertFalse(workspace.isDirty)
        let reopened = JigsawWorkspace()
        reopened.open(path)
        await reopened.waitUntilIdle()
        XCTAssertEqual(reopened.project, workspace.project)
        XCTAssertFalse(reopened.isDirty)
    }

    func testCaptureAndValidationStayInProject() async throws {
        let workspace = JigsawWorkspace()
        try workspace.create(id: "demo:main")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        workspace.addPart(id: "demo:room", clipboard: value)
        await workspace.waitUntilIdle()
        XCTAssertEqual(workspace.project?.parts.count, 1)
        workspace.checkProject()
        await workspace.waitUntilIdle()
        XCTAssertTrue(workspace.findings.contains { $0.location == "Start pool" })
        XCTAssertFalse(workspace.writing)
    }

    func testPendingFieldsSurviveNavigationAndBlockSaveUntilAccepted() async throws {
        let workspace = JigsawWorkspace()
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        let connector = JigsawConnector(point: .zero, name: "demo:door", target: "demo:door", pool: "demo:rooms")
        try workspace.readConnector(connector, revision: 4, part: "demo:start")
        workspace.connectorInput?.finalState = "minecraft:stone"
        workspace.shown = false
        XCTAssertTrue(workspace.hasPendingInput)
        XCTAssertThrowsError(try workspace.readConnector(connector, revision: 5, part: "demo:end"))
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".structurajigsaw")
        workspace.save(to: output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        workspace.discardConnectorInput()
        workspace.editProcessor("demo:rules", creating: true)
        await workspace.waitUntilIdle()
        workspace.processorInputText = #"{"processors":[],"mod:long":9007199254740993}"#
        XCTAssertTrue(workspace.hasPendingInput)
        workspace.applyProcessor()
        await workspace.waitUntilIdle()
        XCTAssertFalse(workspace.hasPendingInput)
        XCTAssertEqual(workspace.project?.processors["demo:rules"]?.fields?["mod:long"], .number(Decimal(string: "9007199254740993")!))
        XCTAssertTrue(workspace.error.isEmpty)
    }

    func testMetadataUndoNeverRestoresAnOlderPartTemplate() async throws {
        let workspace = JigsawWorkspace()
        try workspace.create(id: "demo:main")
        var project = try XCTUnwrap(workspace.project)
        project.generation.depth = 3
        workspace.update(project, label: "Depth")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        let part = try JigsawPart(id: "demo:room", clipboard: value)
        try workspace.installPart(part)
        workspace.undo()
        XCTAssertEqual(workspace.project?.generation.depth, 6)
        XCTAssertEqual(workspace.project?.parts, [part])
        workspace.redo()
        XCTAssertEqual(workspace.project?.generation.depth, 3)
        XCTAssertEqual(workspace.project?.parts, [part])
    }
}
