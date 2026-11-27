import Editing
import Foundation
import TestSupport
import Workshop
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SavedStructureCatalogWorkflowTests: XCTestCase {
    func testBrowsingAndRejectingAnInvalidSavedPayloadKeepsTheDocumentAndClipboard() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        editing.retainClipboard(value)
        let before = await editing.document.snapshot()
        let saved = fixture.root.appendingPathComponent("saved")
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        let file = saved.appendingPathComponent("broken-payload.json")
        let bytes = try JSONSerialization.data(
            withJSONObject: ["format": 1, "name": "Saved room", "tags": ["Village"], "clipboard": ["unreadable": true]])
        try bytes.write(to: file)
        let collection = session.workshop.collection
        collection.configureSavedCopies(directory: saved, legacy: fixture.root.appendingPathComponent("absent"))
        collection.load(saved)
        await collection.waitUntilIdle()
        session.workshop.browseCollection()
        XCTAssertFalse(editing.preparingFile)
        XCTAssertFalse(editing.fileBusy)
        await collection.waitUntilIdle()
        let entry = try XCTUnwrap(collection.matches.first { $0.savedCopy != nil })
        XCTAssertEqual(entry.name, "Saved room")
        XCTAssertFalse(editing.fileBusy)
        XCTAssertThrowsError(try StructureCollectionPreview.render(entry, TestResources.materials(), {}))
        do {
            try await session.workshop.openCollectionEntry(entry, revision: collection.revision)
            XCTFail("An invalid saved payload cannot open as a structure")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertTrue(session.workshop.collectionShown)
        XCTAssertNil(session.workshop.activeEditor)
        let issues = session.issues.issues.count
        session.workshop.pasteCollectionEntry(entry, revision: collection.revision)
        await session.workshop.waitUntilReady()
        XCTAssertGreaterThan(session.issues.issues.count, issues)
        XCTAssertTrue(session.workshop.collectionShown)
        XCTAssertEqual(editing.clipboard?.palette, value.palette)
        XCTAssertEqual(editing.clipboard?.indices, value.indices)
        XCTAssertNil(editing.preview)
        let after = await editing.document.snapshot()
        let history = await editing.document.history()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await session.shutdown()
    }
}
