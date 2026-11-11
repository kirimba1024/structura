import Document
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorkspaceOwnerContractTests: XCTestCase {
    func testReplacedViewerNeverAcquiresCommandsForTheReplacementOrItsSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let old = try XCTUnwrap(root.workshop.activeEditor)
        let previous = root.application.jigsaw.identifier
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let current = try XCTUnwrap(root.workshop.activeEditor)
        let project = root.application.jigsaw.project
        XCTAssertFalse(old === current)
        XCTAssertTrue(old.closing)
        XCTAssertNotEqual(root.application.jigsaw.identifier, previous)
        for command in EditorCommand.allCases {
            XCTAssertFalse(command.enabled(in: old))
            command.perform(in: old)
        }
        for command in WorkspaceCommand.allCases { XCTAssertFalse(command.enabled(in: old)) }
        XCTAssertEqual(root.application.jigsaw.project, project)
        XCTAssertTrue(root.workshop.activeEditor === current)
        XCTAssertTrue(root.application.pendingChanges.isEmpty)
        await root.shutdown()
    }
}
