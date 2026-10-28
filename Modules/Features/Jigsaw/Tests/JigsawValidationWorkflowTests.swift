import Foundation
import Jigsaw
import JigsawCore
import XCTest

@MainActor final class JigsawValidationWorkflowTests: XCTestCase {
    func testStartAnchorFailureIsVisibleAndBlocksExportUntilCorrected() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = JigsawWorkspace()
        workspace.createExample(id: "demo:main")
        await workspace.waitUntilIdle()
        var project = try XCTUnwrap(workspace.project)
        let templates = Dictionary(uniqueKeysWithValues: project.parts.map { ($0.id, $0.template) })
        project.generation.startJigsawName = "demo:typo"
        workspace.update(project, label: "Choose start anchor")
        workspace.checkProject()
        await workspace.waitUntilIdle()
        XCTAssertTrue(workspace.findings.contains { $0.location == "Start anchor" && $0.severity == "error" && $0.part == "demo:start" })
        let output = root.appendingPathComponent("pack")
        workspace.export(to: output)
        await workspace.waitUntilIdle()
        XCTAssertTrue(workspace.error.contains("Start anchor"))
        XCTAssertFalse(workspace.writing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(workspace.project, project)
        project.generation.startJigsawName = "demo:door"
        workspace.update(project, label: "Correct start anchor")
        workspace.checkProject()
        await workspace.waitUntilIdle()
        XCTAssertFalse(workspace.findings.contains { $0.severity == "error" })
        workspace.export(to: output)
        await workspace.waitUntilIdle()
        XCTAssertEqual(workspace.error, "")
        let imported = try JigsawPackImport.pack(output, structure: "demo:main")
        XCTAssertEqual(imported.generation.startJigsawName, "demo:door")
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: imported.parts.map { ($0.id, $0.template) }), templates)
    }
}
