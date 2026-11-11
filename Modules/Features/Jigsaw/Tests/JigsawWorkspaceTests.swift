import Foundation
import Jigsaw
import JigsawCore
import WorldModel
import XCTest

@MainActor final class JigsawWorkspaceTests: XCTestCase {
    func testViewStateNeverChangesTheOpenedPackOrItsFingerprint() async throws {
        let workspace = JigsawWorkspace()
        try await workspace.openExample().value
        let original = workspace.project
        let identifier = workspace.identifier
        let fingerprint = workspace.sourceSHA256
        workspace.view = .top
        workspace.connectionsShown = false
        workspace.selectedInstance = "hall"
        workspace.runtimeSeed = "9223372036854775807"
        let scene = try await workspace.prepareScene()
        XCTAssertGreaterThan(scene.blocks.indices.count, 0)
        XCTAssertEqual(workspace.project, original)
        XCTAssertEqual(workspace.identifier, identifier)
        XCTAssertEqual(workspace.sourceSHA256, fingerprint)
        XCTAssertEqual(fingerprint.count, 64)
        XCTAssertNil(workspace.project?.assembly?.seed)
    }

    func testInvalidAndCancelledOpenKeepThePreviousPreparedResult() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = JigsawWorkspace()
        try await workspace.openExample().value
        let previous = workspace.project
        let identity = workspace.identifier
        let file = root.appendingPathComponent("invalid.structurajigsaw")
        try Data("invalid".utf8).write(to: file)
        do {
            try await workspace.open(file).value
            XCTFail("Invalid input must fail")
        } catch {}
        XCTAssertEqual(workspace.project, previous)
        XCTAssertEqual(workspace.identifier, identity)
        let pending = workspace.openExample()
        workspace.cancel()
        do {
            try await pending.value
            XCTFail("Cancelled input must fail")
        } catch is CancellationError {} catch { XCTFail(error.localizedDescription) }
        XCTAssertEqual(workspace.project, previous)
        XCTAssertEqual(workspace.identifier, identity)
        XCTAssertTrue(workspace.error.isEmpty)
        XCTAssertFalse(workspace.busy)
    }

    func testPreparedFileRemainsByteForByteUnchangedAfterInspection() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".structurajigsaw")
        defer { try? FileManager.default.removeItem(at: file) }
        var project = try JigsawExample.preparedProject(id: "preserved:main")
        project.extras["foreign"] = .object(["number": .number(7), "text": .string("keep")])
        _ = try JigsawProjectFiles.save(project, to: file, expected: nil)
        let bytes = try Data(contentsOf: file)
        let workspace = JigsawWorkspace()
        try await workspace.open(file).value
        workspace.runtimeSeed = "42"
        workspace.view = .isometric
        _ = try await workspace.prepareScene()
        XCTAssertEqual(workspace.project?.extras["foreign"], project.extras["foreign"])
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(workspace.file, file)
    }
}
