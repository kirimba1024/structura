import Assets
import Document
import Editing
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ReferenceWikiNavigationTests: XCTestCase {
    func testOwnedResourceNavigationKeepsBlockItemIdentityBackAndDocumentRedo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: id)
        }
        await editing.waitForAction()
        editing.undo()
        await editing.waitForAction()
        let before = await editing.document.snapshot()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.cursor, 0)
        for kind in [WikiSchema.Kind.block, .item] {
            session.sheet = .reference
            XCTAssertFalse(session.canChangeEditorMode)
            session.openReferenceResource(.init(resourceID: "minecraft:stone", kind: kind))
            XCTAssertNil(session.sheet)
            XCTAssertEqual(session.editorMode, .wiki)
            XCTAssertEqual(session.wiki.entryID, "minecraft:stone")
            XCTAssertEqual(session.wiki.entryKind, kind.rawValue)
        }
        XCTAssertTrue(session.wiki.goBack())
        XCTAssertEqual(session.wiki.entryID, "minecraft:stone")
        XCTAssertEqual(session.wiki.entryKind, "block")
        let after = await editing.document.snapshot()
        let afterHistory = await editing.document.history()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(afterHistory, history)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testBusyAndStaleReferenceCommandsDoNotCloseTheCurrentSheetOrChangeWiki() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let began = expectation(description: "Accepted operation held")
        let gate = ReferenceWikiWorkGate(began)
        defer { Task { await gate.release() } }
        editing.perform { _, _ in
            await gate.wait()
            throw CancellationError()
        }
        await fulfillment(of: [began], timeout: 5)
        XCTAssertTrue(editing.busy)
        let before = session.wiki.entryID
        let target = WikiSchema.Resource(resourceID: "minecraft:cow", kind: .entity)
        session.sheet = .reference
        session.openReferenceResource(target)
        XCTAssertEqual(session.sheet, .reference)
        XCTAssertEqual(session.wiki.entryID, before)
        await gate.release()
        await editing.waitForAction()
        session.sheet = .issues
        session.openReferenceResource(target)
        XCTAssertEqual(session.sheet, .issues)
        XCTAssertEqual(session.wiki.entryID, before)
        session.sheet = nil
        session.openReferenceResource(target)
        XCTAssertNil(session.sheet)
        XCTAssertEqual(session.wiki.entryID, before)
        session.sheet = .reference
        session.openReferenceResource(target)
        XCTAssertNil(session.sheet)
        XCTAssertEqual(session.wiki.entryID, "minecraft:cow")
        XCTAssertEqual(session.wiki.entryKind, "entity")
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testOwnedBookLeavesIsolationWithoutLosingTheNewStructure() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let editing = try XCTUnwrap(root.editing)
        let bytes = try Data(contentsOf: fixture.file)
        editing.select(BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 2, y: 0, z: 2)))
        await editing.waitForSelection()
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let isolated = try XCTUnwrap(child.editing)
        let before = await isolated.document.snapshot()
        let history = await isolated.document.history()
        XCTAssertTrue(isolated.isNewStructure)
        child.sheet = .issues
        child.openReferenceResource(.init(resourceID: "minecraft:piglin", kind: .entity))
        XCTAssertTrue(root.workshop.activeEditor === child)
        XCTAssertEqual(child.sheet, .issues)
        child.sheet = .reference
        child.openReferenceResource(.init(resourceID: "minecraft:piglin", kind: .entity))
        XCTAssertNil(child.sheet)
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertTrue(root.applicationRoot.isolatedDocument === child)
        XCTAssertEqual(root.wiki.entryID, "minecraft:piglin")
        XCTAssertEqual(root.wiki.entryKind, "entity")
        let after = await isolated.document.snapshot()
        let afterHistory = await isolated.document.history()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(afterHistory, history)
        XCTAssertTrue(isolated.isNewStructure)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }
}

private actor ReferenceWikiWorkGate {
    private let began: XCTestExpectation
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    init(_ began: XCTestExpectation) { self.began = began }
    func wait() async {
        began.fulfill()
        if released { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}
