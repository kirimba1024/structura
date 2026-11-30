import Concurrency
import Editing
import Formats
import Foundation
import Synchronization
import TestSupport
import Workshop
import WorldFiles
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
        session.workshop.openCollectionEntry(entry, revision: collection.revision)
        await session.workshop.waitUntilReady()
        XCTAssertEqual(session.workshop.collectionOpenFailure?.name, entry.name)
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

    func testOfflineFolderKeepsLocalOpenPasteAndSaveAvailableUntilRetryRestoresFilesAndMarks() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let folder = fixture.root.appendingPathComponent("External folder")
        let detached = fixture.root.appendingPathComponent("Disconnected")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try StructureFormat.write(fixture.value, to: folder.appendingPathComponent("Tower.nbt"))
        let folderListing = try StructureCollectionIndex.scan(folder)
        let tower = try XCTUnwrap(folderListing.entries.first)
        let notes = CollectionNotesStore(directory: fixture.root.appendingPathComponent("Marks"))
        let mark = CollectionNote(review: .good, inPack: true)
        _ = try notes.save([tower.id: mark], root: folderListing.root, expected: notes.load(folderListing.root))
        try FileManager.default.moveItem(at: folder, to: detached)
        session.application.preferences.structureCollection = folder

        let saved = fixture.root.appendingPathComponent("Saved copies")
        let anchor = BlockPosition(x: 1, y: 0, z: 2)
        _ = try FragmentLibrary.save(.init(name: "Local tower", tags: ["House"], anchor: anchor, clipboard: fixture.value), to: saved)
        session.application.workshop = StructureWorkshop(application: session.application, notesStore: notes)
        let workshop = session.workshop
        let collection = workshop.collection
        collection.configureSavedCopies(directory: saved, legacy: fixture.root.appendingPathComponent("Legacy"))
        workshop.browseCollection()
        await collection.waitUntilIdle()
        XCTAssertTrue(collection.isReady)
        XCTAssertNotNil(collection.listing?.folderFailure)
        XCTAssertEqual(collection.matches.map(\.name), ["Local tower"])
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Collection folder unavailable") })
        workshop.saveClipboardToLibrary(.init(clipboard: fixture.value, name: "Another tower", tags: "", anchor: .zero))
        await workshop.waitForAcceptedWrites()
        await collection.waitUntilIdle()
        XCTAssertEqual(collection.matches.map(\.name), ["Another tower", "Local tower"])
        XCTAssertNotNil(collection.listing?.folderFailure)

        collection.format = CollectionEntry.savedFormat
        let local = try XCTUnwrap(collection.matches.first { $0.name == "Local tower" })
        workshop.pasteCollectionEntry(local, revision: collection.revision)
        await workshop.waitUntilReady()
        XCTAssertFalse(workshop.collectionShown)
        XCTAssertEqual(editing.placement.stamp?.anchor, anchor)
        let pasted = try XCTUnwrap(session.application.clipboard)
        XCTAssertEqual(pasted.name, "Local tower")

        workshop.browseCollection()
        await collection.waitUntilIdle()
        let currentLocal = try XCTUnwrap(collection.matches.first { $0.file == local.file })
        workshop.openCollectionEntry(currentLocal, revision: collection.revision)
        await workshop.waitUntilReady()
        XCTAssertFalse(workshop.collectionShown)
        XCTAssertTrue(workshop.activeEditor?.editing?.isNewStructure == true)
        XCTAssertEqual(session.application.clipboard?.id, pasted.id)

        workshop.browseCollection()
        await collection.waitUntilIdle()
        try FileManager.default.moveItem(at: detached, to: folder)
        collection.format = ""
        collection.refresh()
        await collection.waitUntilIdle()
        XCTAssertNil(collection.listing?.folderFailure)
        XCTAssertEqual(collection.matches.filter(\.supportsReview).map(\.id), [tower.id])
        XCTAssertEqual(collection.note(for: tower.id), mark)
        XCTAssertEqual(session.application.preferences.structureCollection?.standardizedFileURL.path, folder.standardizedFileURL.path)
        await session.shutdown()
    }

    func testOpenOwnsTheFirstClickRetryUsesCurrentCardAndCancelKeepsTheRoom() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let scheduler = WorkScheduler()
        let work = WorkPool(name: "Saved copy opening", count: 1, scheduler: scheduler)
        session.application.workshop = StructureWorkshop(application: session.application, files: work)
        let workshop = session.workshop
        try await workshop.create(fixture.value, to: fixture.root.appendingPathComponent("Previous.nbt"))
        let previous = try XCTUnwrap(workshop.activeEditor)
        let saved = fixture.root.appendingPathComponent("Saved")
        let second = try FragmentLibrary.save(.init(name: "Second", tags: [], anchor: .zero, clipboard: fixture.value), to: saved)
        let first = saved.appendingPathComponent("first.json")
        try JSONSerialization.data(withJSONObject: ["format": 1, "name": "First broken", "tags": [], "clipboard": false]).write(to: first)
        let collection = workshop.collection
        collection.configureSavedCopies(directory: saved, legacy: fixture.root.appendingPathComponent("Legacy"))
        workshop.browseCollection()
        await collection.waitUntilIdle()
        let firstEntry = try XCTUnwrap(collection.matches.first { $0.file.path == first.path })
        let secondEntry = try XCTUnwrap(collection.matches.first { $0.file.path == second.path })
        workshop.openCollectionEntry(firstEntry, revision: collection.revision)
        workshop.openCollectionEntry(secondEntry, revision: collection.revision)
        XCTAssertTrue(workshop.busy)
        XCTAssertEqual(workshop.collectionOpenEntry, firstEntry)
        await workshop.waitUntilReady()
        XCTAssertTrue(workshop.activeEditor === previous)
        XCTAssertEqual(workshop.collectionOpenFailure?.name, "First broken")
        XCTAssertEqual(workshop.collectionOpenFailure?.file, firstEntry.file)
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Unable to open First broken") })

        try FileManager.default.removeItem(at: first)
        collection.refresh()
        await collection.waitUntilIdle()
        XCTAssertNil(workshop.collectionEntryToRetry)
        workshop.retryCollectionOpen()
        XCTAssertNil(workshop.collectionOpenEntry)
        let repaired = FragmentRecord(name: "Repaired first", tags: [], anchor: .zero, clipboard: fixture.value)
        try JSONEncoder().encode(repaired).write(to: first, options: .atomic)
        collection.refresh()
        await collection.waitUntilIdle()
        XCTAssertNotEqual(workshop.collectionEntryToRetry, firstEntry)
        XCTAssertEqual(workshop.collectionEntryToRetry?.name, repaired.name)
        workshop.retryCollectionOpen()
        await workshop.waitUntilReady()
        let room = try XCTUnwrap(workshop.activeEditor)
        XCTAssertFalse(room === previous)
        XCTAssertFalse(workshop.collectionShown)
        let editing = try XCTUnwrap(room.editing)
        XCTAssertEqual(editing.structure?.file.deletingPathExtension().lastPathComponent, repaired.name)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        editing.perform { document, id in try await document.fill(BlockSelection(point, point), with: .air, id: id) }
        await editing.waitForAction()
        let history = editing.statusModel.history
        XCTAssertTrue(editing.hasUnsavedChanges)
        let camera = room.camera.position

        workshop.browseCollection()
        await collection.waitUntilIdle()
        let updated = try XCTUnwrap(collection.matches.first { $0.file.path == second.path })
        let readStarted = expectation(description: "Saved copy read is in progress")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let started = Mutex(false)
        scheduler.configure(.profile) { _, run in
            let first = started.withLock { started in
                defer { started = true }
                return !started
            }
            if first {
                readStarted.fulfill()
                release.wait()
            }
            return run()
        }
        workshop.openCollectionEntry(updated, revision: collection.revision)
        await fulfillment(of: [readStarted], timeout: 5)
        XCTAssertTrue(workshop.cancelCollectionOpen())
        release.signal()
        await workshop.waitUntilReady()
        XCTAssertNil(workshop.collectionOpenFailure)
        XCTAssertFalse(workshop.busy)
        XCTAssertTrue(workshop.activeEditor === room)
        XCTAssertTrue(workshop.collectionShown)
        XCTAssertEqual(room.camera.position, camera)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertTrue(editing.hasUnsavedChanges)
        await session.shutdown()
    }
}
