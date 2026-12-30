import AppKit
import Assets
import Concurrency
import CryptoKit
import Diagnostics
import Document
import Editing
import Formats
import Meshing
import Observation
import PixelUI
import SwiftUI
import Synchronization
import TestSupport
import Voxel
import Workshop
import WorldModel
import XCTest

@testable import Shell

@MainActor final class StructureCollectionWorkflowTests: XCTestCase {
    func testSaveClipboardInStructuresDoesNotRequireAnEditorAndShutdownWaitsForIt() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let session = fixture.session
        let folder = fixture.root.appendingPathComponent("SavedCopies")
        session.workshop.collection.configureSavedCopies(directory: folder)
        XCTAssertNil(session.editing)
        session.workshop.saveClipboardToLibrary(.init(clipboard: fixture.value, name: "Library copy", tags: "house", anchor: .zero))
        XCTAssertNotNil(session.workshop.librarySave)
        await session.shutdown()
        XCTAssertNil(session.workshop.librarySave)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertFalse(files.isEmpty)
        XCTAssertEqual(session.workshop.librarySaveMessage, "Copy saved to Structures")
        XCTAssertNil(session.editing)
    }

    func testQuitFinishesAcceptedMarksAndRecordsWriteFailure() async throws {
        for conflict in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let session = fixture.session
            let work = WorkPool(name: "Held collection marks", count: 1)
            let store = CollectionNotesStore(directory: fixture.root.appendingPathComponent("Notes"))
            session.application.workshop = StructureWorkshop(application: session.application, files: work, notesStore: store)
            let workshop = session.workshop
            workshop.collectionShown = true
            let collection = workshop.collection
            collection.configureSavedCopies(directory: nil)
            collection.load(fixture.root)
            await collection.waitUntilIdle()
            let listing = try XCTUnwrap(collection.listing)
            let entry = try XCTUnwrap(collection.pageEntries.first)
            let snapshot = try store.load(listing.root)
            let requested = CollectionNote(review: .needsFix, inPack: true)
            let competing = CollectionNote(review: .good)
            let worker = DispatchSemaphore(value: 0)
            defer { worker.signal() }
            let entered = expectation(description: "Collection worker held before saving marks")
            let holding = Task {
                try await work.run {
                    entered.fulfill()
                    worker.wait()
                }
            }
            await fulfillment(of: [entered], timeout: 5)
            collection.mark(requested, for: entry.id)
            XCTAssertTrue(collection.saving)
            XCTAssertNil(session.editing)
            if conflict { _ = try store.save([entry.id: competing], root: listing.root, expected: snapshot) }

            var finishes = 0
            session.exit.terminate = {
                XCTAssertFalse(collection.saving)
                XCTAssertEqual(collection.notesFailure.isEmpty, !conflict)
                XCTAssertEqual(collection.marksAvailable, !conflict)
                finishes += 1
            }
            session.exit.request()
            session.exit.quit()
            XCTAssertTrue(session.exit.busy)
            XCTAssertEqual(finishes, 0)
            XCTAssertFalse(session.closing)
            worker.signal()
            try await holding.value
            await session.exit.waitForSaving()
            XCTAssertEqual(finishes, 1)
            if conflict {
                XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Unable to save collection marks") })
            }
            let reopened = StructureCollection(store: store, work: work)
            reopened.load(listing.root)
            await reopened.waitUntilIdle()
            XCTAssertEqual(reopened.note(for: entry.id), conflict ? competing : requested)
            await session.shutdown()
        }
    }

    func testSaveCopyRefreshesOnceAfterAcceptedMarksAndResumesAfterClosing() async throws {
        for closeDuringSave in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let session = fixture.session
            let saved = fixture.root.appendingPathComponent("Saved copies")
            let store = CollectionNotesStore(directory: fixture.root.appendingPathComponent("Notes"))
            let scheduler = WorkScheduler()
            let work = WorkPool(name: "Collection writes and refresh", count: 1, scheduler: scheduler)
            session.application.workshop = StructureWorkshop(application: session.application, files: work, notesStore: store)
            let workshop = session.workshop
            let collection = workshop.collection
            collection.configureSavedCopies(directory: saved, legacy: fixture.root.appendingPathComponent("Legacy"))
            session.application.preferences.structureCollection = fixture.root
            workshop.browseCollection()
            await collection.waitUntilIdle()
            let listing = try XCTUnwrap(collection.listing)
            let entry = try XCTUnwrap(listing.entries.first { $0.supportsReview })
            let baseline = try XCTUnwrap(scheduler.report().categories.first?.accepted)

            let copyStarted = expectation(description: "Save copy is held")
            let marksStarted = expectation(description: "Accepted marks are held")
            let copyRelease = DispatchSemaphore(value: 0)
            let marksRelease = DispatchSemaphore(value: 0)
            defer {
                copyRelease.signal()
                marksRelease.signal()
            }
            let jobs = Mutex(0)
            scheduler.configure(.profile) { _, run in
                let position = jobs.withLock {
                    $0 += 1
                    return $0
                }
                if position == 1 {
                    copyStarted.fulfill()
                    copyRelease.wait()
                } else if position == 2 {
                    marksStarted.fulfill()
                    marksRelease.wait()
                }
                return run()
            }
            workshop.saveClipboardToLibrary(.init(clipboard: fixture.value, name: "New building", tags: "house", anchor: .zero))
            await fulfillment(of: [copyStarted], timeout: 5)
            let note = CollectionNote(inPack: true)
            collection.mark(note, for: entry.id)
            XCTAssertTrue(collection.saving)
            if closeDuringSave { workshop.collectionShown = false }
            let copySaved = expectation(description: "Saved copy reaches the workspace")
            withObservationTracking {
                _ = workshop.librarySaveMessage
            } onChange: {
                copySaved.fulfill()
            }
            copyRelease.signal()
            await fulfillment(of: [marksStarted, copySaved], timeout: 5)
            XCTAssertEqual(workshop.librarySaveMessage, "Copy saved to Structures")
            XCTAssertTrue(collection.saving)
            XCTAssertEqual(scheduler.report().categories.first?.accepted, baseline + 2)
            if closeDuringSave { workshop.browseCollection() }
            XCTAssertTrue(workshop.collectionShown)
            XCTAssertFalse(collection.loading)

            marksRelease.signal()
            await workshop.waitForAcceptedWrites()
            await collection.waitUntilIdle()
            XCTAssertEqual(scheduler.report().categories.first?.accepted, baseline + 3)
            XCTAssertEqual(collection.note(for: entry.id), note)
            XCTAssertEqual(try store.load(listing.root).notes[entry.id], note)
            XCTAssertEqual(collection.matches.filter { $0.savedCopy != nil }.map(\.name), ["New building"])
            await session.shutdown()
        }
    }

    func testCollectionPublishesResourceWarningsBeforeAnyDocumentIsOpened() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let session = fixture.session
        let texture = "assets/minecraft/textures/block/stone.png"
        let pack = fixture.root.appendingPathComponent("broken-texture.zip")
        try TestResources.archive([(texture, Data("broken PNG".utf8))]).data.write(to: pack)
        session.application.resourcePacks = [pack]
        let client = try XCTUnwrap(session.client)
        let materials = try await session.application.resources.load(from: client, packs: [pack], using: .graphics)
        let warning = try XCTUnwrap(materials.resourceIssues.first { $0.contains(texture) })
        XCTAssertNil(session.editing)
        session.workshop.collection.configureSavedCopies(directory: nil)
        session.workshop.browseCollection()
        let collection = session.workshop.collection
        collection.load(fixture.root)
        await collection.waitUntilIdle()
        let panel = StructureCollectionPanel(session: session)
        await panel.prepareResources()
        XCTAssertEqual(session.issues.errorCount, 0)
        XCTAssertGreaterThan(session.issues.warningCount, 0)
        let entry = try XCTUnwrap(collection.pageEntries.first)
        collection.show(entry.id)
        await collection.waitUntilIdle()
        XCTAssertNotNil(collection.previews[entry.id]?.image)
        session.workshop.collectionShown = false
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        await StructureCollectionPanel(session: session).prepareResources()
        let recorded = session.issues.issues.filter { $0.text.contains(texture) }
        XCTAssertEqual(recorded.map(\.text), [warning])
        XCTAssertEqual(recorded.first?.severity, .warning)
        XCTAssertEqual(recorded.first?.occurrences, 1)
        let invalidClient = fixture.root.appendingPathComponent("invalid.jar")
        try Data("invalid archive".utf8).write(to: invalidClient)
        session.application.chosenClient = invalidClient
        let errors = session.issues.errorCount
        await StructureCollectionPanel(session: session).prepareResources()
        XCTAssertEqual(session.issues.errorCount, errors + 1)
        XCTAssertTrue(session.issues.issues.contains { $0.severity == .error && $0.text.hasPrefix("Unable to load resources: ") })
        await session.shutdown()
    }

    func testMaterialWarningsAreBoundedAndRepeatedPresentationKeepsTheSameLog() {
        let issues = IssueLog(directory: nil)
        let warnings = (0..<200).map { "Resource warning \($0)" }
        issues.reportResourceWarnings(warnings)
        XCTAssertEqual(issues.occurrenceCount, 128)
        XCTAssertEqual(issues.issues.last?.text, warnings[127])
        XCTAssertEqual(issues.errorCount, 0)
        issues.reportResourceWarnings(warnings)
        XCTAssertEqual(issues.occurrenceCount, 128)
        XCTAssertEqual(issues.issues.last?.text, warnings[127])
    }

    func testPaletteAndLegacyPreviewNotesKeepTheCardsAvailableAndOnlyFailuresReachIssues() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        guard case .compound(var root) = try StructureFormat.root(value, spongeVersion: nil),
            let palette = root.removeValue(forKey: "palette")
        else { return XCTFail("Unable to prepare the palette fixture") }
        root["palettes"] = .list(type: 9, [palette, palette])
        let files = fixture.root.appendingPathComponent("Structures")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let variants = files.appendingPathComponent("Variants.nbt")
        try StructureFormat.writeRoot(.compound(root), to: variants)
        let broken = files.appendingPathComponent("Broken.nbt")
        try Data("broken".utf8).write(to: broken)

        let legacy = fixture.root.appendingPathComponent("Legacy")
        let pointer = legacy.appendingPathComponent("Saved Stone")
        let version = String(repeating: "a", count: 32)
        let bundle = pointer.appendingPathComponent(version)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let fragment = bundle.appendingPathComponent("fragment.nbt")
        let footprint = bundle.appendingPathComponent("footprint.json")
        try StructureFormat.write(value, to: fragment)
        try Data("null".utf8).write(to: footprint)
        var filesWithHashes: [String: String] = [:]
        for file in [fragment, footprint] {
            filesWithHashes[file.lastPathComponent] = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
        }
        let record = try JSONSerialization.data(
            withJSONObject: ["schema": 1, "name": "Saved Stone", "files": filesWithHashes, "anchor": [0, 0, 0]])
        try record.write(to: bundle.appendingPathComponent("record.json"))
        try JSONSerialization.data(withJSONObject: ["current": version]).write(to: pointer.appendingPathComponent("current.json"))

        let workshop = session.workshop
        let collection = workshop.collection
        collection.configureSavedCopies(directory: fixture.root.appendingPathComponent("Saved"), legacy: legacy)
        collection.load(files)
        await collection.waitUntilIdle()
        workshop.browseCollection()
        await collection.waitUntilIdle()
        await StructureCollectionPanel(session: session, materials: editing.exportMaterials).prepareResources()
        let errors = session.issues.errorCount
        let paletteEntry = try XCTUnwrap(collection.pageEntries.first { $0.file.lastPathComponent == variants.lastPathComponent })
        let legacyEntry = try XCTUnwrap(collection.pageEntries.first { $0.savedCopy?.legacy == true })
        for entry in [paletteEntry, legacyEntry] { collection.show(entry.id) }
        await collection.waitUntilIdle()
        let preview = try XCTUnwrap(collection.previews[paletteEntry.id])
        XCTAssertNotNil(preview.image)
        XCTAssertEqual(preview.note, "First of 2 palettes")
        XCTAssertNil(preview.issue)
        let legacyPreview = try XCTUnwrap(collection.previews[legacyEntry.id])
        XCTAssertNil(legacyPreview.image)
        XCTAssertTrue(legacyPreview.note.hasPrefix("Open or Paste"))
        XCTAssertNil(legacyPreview.issue)
        XCTAssertEqual(session.issues.errorCount, errors)

        let brokenEntry = try XCTUnwrap(collection.pageEntries.first { $0.file.lastPathComponent == broken.lastPathComponent })
        collection.show(brokenEntry.id)
        await collection.waitUntilIdle()
        let reason = try XCTUnwrap(collection.previews[brokenEntry.id]?.issue)
        XCTAssertEqual(session.issues.errorCount, errors + 1)
        XCTAssertTrue(session.issues.issues.contains { $0.severity == .error && $0.text == brokenEntry.id + ": " + reason })

        workshop.pasteCollectionEntry(legacyEntry, revision: collection.revision)
        await workshop.waitUntilReady()
        XCTAssertFalse(workshop.collectionShown)
        XCTAssertTrue(editing.canPaintStructure, editing.statusModel.fileMessage)
        XCTAssertEqual(editing.clipboard?.indices, value.indices)
        workshop.browseCollection()
        await collection.waitUntilIdle()
        workshop.openCollectionEntry(legacyEntry, revision: collection.revision)
        await workshop.waitUntilReady()
        let room = try XCTUnwrap(workshop.activeEditor)
        let roomEditing = try XCTUnwrap(room.editing)
        XCTAssertFalse(workshop.collectionShown)
        let copied = session.application.clipboard?.id
        for file in [fragment, footprint] {
            let original = try Data(contentsOf: file)
            try Data("damaged".utf8).write(to: file)
            workshop.browseCollection()
            await collection.waitUntilIdle()
            let entry = try XCTUnwrap(collection.pageEntries.first { $0.savedCopy?.legacy == true })
            workshop.openCollectionEntry(entry, revision: collection.revision)
            await workshop.waitUntilReady()
            XCTAssertTrue(workshop.collectionOpenFailure?.message.contains("checksum mismatch") == true)
            workshop.pasteCollectionEntry(entry, revision: collection.revision)
            await workshop.waitUntilReady()
            XCTAssertTrue(roomEditing.statusModel.fileMessage.contains("checksum mismatch"))
            XCTAssertTrue(workshop.activeEditor === room)
            XCTAssertTrue(workshop.collectionShown)
            XCTAssertEqual(session.application.clipboard?.id, copied)
            try original.write(to: file)
        }
        await session.shutdown()
    }

    func testCancelledCollectionResourcePreparationDoesNotPublishLateWarnings() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let session = fixture.session
        let warning = "Cancelled collection resources must stay unpublished"
        let materials = MaterialLibrary(textures: [], layers: [:], resourceIssues: [warning])
        let panel = StructureCollectionPanel(session: session, materials: materials)
        let preparation = Task { await panel.prepareResources() }
        preparation.cancel()
        await preparation.value
        XCTAssertFalse(session.issues.issues.contains { $0.text.contains(warning) })
        XCTAssertNil(session.editing)
        await session.shutdown()
    }

    func testCollectionRoutesOneOfHundredAndThousandFilesThroughEditUndoRedoAndSave() async throws {
        for count in [100, 1000] {
            let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let workshop = session.workshop
            let parent = try XCTUnwrap(session.editing)
            let parentBytes = try Data(contentsOf: fixture.file)
            let camera = session.cameraPresentation
            let folder = fixture.root.appendingPathComponent("Collection").resolvingSymlinksInPath()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard case .compound(var fields) = try StructureFormat.root(fixture.value, spongeVersion: nil) else {
                throw WorldError.invalid("Invalid fixture root")
            }
            fields["AuthorForeignField"] = .long(20_261_029)
            let root = NBT.compound(fields)
            let bytes = try StructureFormat.encodedRoot(root, format: .nbt)
            let files = try (0..<count).map { index in
                let file = folder.appendingPathComponent(String(format: "house-%04d.nbt", index))
                try bytes.write(to: file)
                return file
            }
            let before = try files.map { Data(SHA256.hash(data: try Data(contentsOf: $0))) }
            session.application.preferences.structureCollection = folder
            let memory = ProcessMemory.read()
            let start = ContinuousClock.now
            workshop.collection.configureSavedCopies(directory: nil)
            workshop.browseCollection()
            await workshop.collection.waitUntilIdle()
            let listed = start.duration(to: .now)
            XCTAssertTrue(workshop.collectionShown)
            XCTAssertEqual(workshop.collection.matches.count, count)
            XCTAssertTrue(workshop.collection.previews.isEmpty)
            XCTAssertTrue(session.editing === parent)
            XCTAssertEqual(session.cameraPresentation, camera)
            let materials = try TestResources.materials()
            workshop.collection.setMaterials(materials)
            let firstCards = Array(workshop.collection.pageEntries.prefix(12))
            let previewsStart = ContinuousClock.now
            for entry in firstCards { workshop.collection.show(entry.id) }
            await workshop.collection.waitUntilIdle()
            let previewsTime = previewsStart.duration(to: .now)
            XCTAssertEqual(workshop.collection.previews.count, 12)
            XCTAssertLessThanOrEqual(workshop.collection.cachedPixelBytes, 12 * 128 * 128 * 4)
            let warmStart = ContinuousClock.now
            for entry in firstCards {
                workshop.collection.hide(entry.id)
                workshop.collection.show(entry.id)
            }
            await workshop.collection.waitUntilIdle()
            let warmTime = warmStart.duration(to: .now)
            let selected = try XCTUnwrap(workshop.collection.matches.first)
            workshop.collection.mark(CollectionNote(review: .needsFix, inPack: true), for: selected.id)
            await workshop.collection.waitUntilIdle()
            workshop.collection.query = "house-0000"
            workshop.collection.filter = .needsFix
            XCTAssertEqual(workshop.collection.matches.map(\.id), [selected.id])
            let openStart = ContinuousClock.now
            workshop.openCollectionEntry(selected, revision: workshop.collection.revision)
            await workshop.waitUntilReady()
            let openTime = openStart.duration(to: .now)
            let child = try XCTUnwrap(workshop.activeEditor)
            let editing = try XCTUnwrap(child.editing)
            XCTAssertFalse(workshop.collectionShown)
            XCTAssertFalse(editing === parent)
            XCTAssertEqual(editing.structure?.file, selected.file)
            let point = BlockPosition(x: 1, y: 0, z: 1)
            let selection = BlockSelection(point, point)
            let state = BlockState(name: "minecraft:gold_block", properties: [:])
            editing.perform { document, id in try await document.fill(selection, with: state, id: id) }
            await editing.waitForAction()
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.readSelection(selection)
            XCTAssertEqual(undone.state(.zero)?.name, "minecraft:stone")
            editing.redo()
            await editing.waitForAction()
            let saveStart = ContinuousClock.now
            try await editing.saveAccepted()
            let saveTime = saveStart.duration(to: .now)
            let saved = try StructureFormat.decode(Data(contentsOf: selected.file), format: .nbt)
            XCTAssertEqual(saved["AuthorForeignField"], .long(20_261_029))
            let loaded = try StructureFormat.read(selected.file)
            XCTAssertEqual(loaded.state(point), state)
            XCTAssertEqual(loaded.objects.first?.data["CustomChest"], .long(99))
            XCTAssertEqual(try Data(contentsOf: fixture.file), parentBytes)
            for (index, file) in files.enumerated() where file != selected.file {
                XCTAssertEqual(Data(SHA256.hash(data: try Data(contentsOf: file))), before[index])
            }
            workshop.collection.configureSavedCopies(directory: nil)
            workshop.browseCollection()
            await workshop.collection.waitUntilIdle()
            XCTAssertEqual(workshop.collection.query, "house-0000")
            XCTAssertEqual(workshop.collection.filter, .needsFix)
            XCTAssertTrue(workshop.activeEditor === child)
            XCTAssertEqual(workshop.collection.matches.map(\.id), [selected.id])
            workshop.collectionShown = false
            XCTAssertTrue(workshop.activeEditor === child)
            let report: [String: Any] = [
                "entries": count, "fixture_size": [8, 4, 8], "listed_seconds": seconds(listed), "first_12_previews_seconds": seconds(previewsTime),
                "warm_12_previews_seconds": seconds(warmTime), "open_one_seconds": seconds(openTime), "save_one_seconds": seconds(saveTime),
                "cached_image_bytes": 12 * 128 * 128 * 4, "memory_before": memory?.fields as Any? ?? NSNull(),
                "memory_after": ProcessMemory.read()?.fields as Any? ?? NSNull(),
                "measurement": "Single descriptive fixture run; process memory includes editor and shared resources",
            ]
            let measurement = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
            print("CAT28-01_MEASUREMENT " + String(decoding: measurement, as: UTF8.self))
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                try measurement.write(to: URL(fileURLWithPath: directory).appendingPathComponent("collection-\(count)-measurement.json"))
            }
            await session.shutdown()
        }
    }

    func testFailedAndCancelledReplacementPreservesTheActiveStructureAndCatalog() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let workshop = session.workshop
        let file = fixture.root.appendingPathComponent("Editable.nbt")
        try StructureFormat.write(fixture.value, to: file)
        try await workshop.openForEditing(file)
        let previous = try XCTUnwrap(workshop.activeEditor)
        let editing = try XCTUnwrap(previous.editing)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let selection = BlockSelection(point, point)
        editing.perform { document, id in try await document.fill(selection, with: .air, id: id) }
        await editing.waitForAction()
        let history = editing.statusModel.history
        let revision = editing.documentRevision
        workshop.collection.configureSavedCopies(directory: nil)
        workshop.browseCollection()
        let broken = fixture.root.appendingPathComponent("Broken.schem")
        try Data("broken".utf8).write(to: broken)
        do {
            try await workshop.openForEditing(broken)
            XCTFail("Corrupt structure opened")
        } catch {}
        XCTAssertTrue(workshop.collectionShown)
        XCTAssertTrue(workshop.activeEditor === previous)
        XCTAssertTrue(previous.editing === editing)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertTrue(editing.hasUnsavedChanges)
        let other = fixture.root.appendingPathComponent("Other.nbt")
        try StructureFormat.write(fixture.value, to: other)
        try await workshop.openForEditing(other)
        XCTAssertTrue(workshop.collectionShown)
        XCTAssertTrue(workshop.activeEditor === previous)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertEqual(try StructureFormat.read(file).state(point)?.name, "minecraft:stone")
        workshop.collection.load(fixture.root)
        await workshop.collection.waitUntilIdle()
        let entry = try XCTUnwrap(workshop.collection.listing?.entries.first { $0.file.lastPathComponent == "Other.nbt" })
        let ticket = workshop.collection.revision
        workshop.collection.load(fixture.root.appendingPathComponent("missing"))
        workshop.openCollectionEntry(entry, revision: ticket)
        XCTAssertNil(workshop.collectionOpenEntry)
        await workshop.collection.waitUntilIdle()
        XCTAssertTrue(workshop.activeEditor === previous)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertTrue(workshop.collectionShown)
        workshop.collectionShown = false
        XCTAssertTrue(workshop.activeEditor === previous)
        await session.shutdown()
    }

    func testCollectionFolderPreferenceRestoresWithoutOpeningOrScanningIt() throws {
        let suite = "Structura.CollectionPreferences." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = WorkspacePreferences(defaults: defaults)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Collection-" + UUID().uuidString)
        first.structureCollection = folder
        let restored = WorkspacePreferences(defaults: defaults)
        XCTAssertEqual(restored.structureCollection, folder)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), preferences: restored)
        XCTAssertNil(session.workshop.collection.listing)
        XCTAssertNil(session.workshop.collection.requestedFolder)
        XCTAssertFalse(session.workshop.collectionShown)
        XCTAssertNil(session.editing)
    }

    func testCatalogBlocksHiddenDocumentCommandsAndKeepsHelpQuitAndBackOnTheActiveEditor() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let workshop = session.workshop
        let parent = try XCTUnwrap(session.editing)
        let file = fixture.root.appendingPathComponent("Child.nbt")
        try StructureFormat.write(fixture.value, to: file)
        try await workshop.openForEditing(file)
        let child = try XCTUnwrap(workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        let selection = BlockSelection(BlockPosition(x: 1, y: 0, z: 1), BlockPosition(x: 1, y: 0, z: 1))
        editing.perform { document, id in try await document.fill(selection, with: .air, id: id) }
        await editing.waitForAction()
        let history = editing.statusModel.history
        let parentHistory = parent.statusModel.history
        let revision = editing.documentRevision
        let bytes = try Data(contentsOf: file)
        let camera = AsyncTestCheckpoint(child.cameraPresentation)
        XCTAssertTrue(EditorCommand.undo.enabled(in: child))
        workshop.collection.configureSavedCopies(directory: nil)
        workshop.browseCollection()
        XCTAssertTrue(workshop.documentForPresentation === child)
        XCTAssertFalse(child.acceptsSceneInput)
        XCTAssertFalse(child.canChangeEditorMode)
        XCTAssertFalse(EditorCommand.undo.enabled(in: child))
        XCTAssertFalse(EditorCommand.save.enabled(in: child))
        EditorCommand.undo.perform(in: child)
        EditorCommand.save.perform(in: child)
        await editing.waitForAction()
        let menus = ApplicationMenu(session: session)
        let fileMenu = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        XCTAssertNil(fileMenu.item(withTitle: "Import structure…"))
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertEqual(parent.statusModel.history, parentHistory)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let help = try XCTUnwrap(menus.root.item(withTitle: "Help")?.submenu)
        try invoke(try XCTUnwrap(help.item(withTitle: "Issues…")))
        XCTAssertEqual(child.sheet, .issues)
        XCTAssertNil(session.sheet)
        XCTAssertTrue(WorkspaceSheetContent(session: try XCTUnwrap(workshop.documentForPresentation), sheet: .issues).session === child)
        child.sheet = nil
        try invoke(try XCTUnwrap(help.item(withTitle: "Controls and keys…")))
        XCTAssertEqual(child.sheet, .controls)
        child.sheet = nil
        session.exit.request()
        XCTAssertEqual(child.sheet, .exit)
        XCTAssertTrue(workshop.collectionShown)
        session.exit.continueEditing()
        XCTAssertNil(child.sheet)
        XCTAssertTrue(workshop.collectionShown)
        XCTAssertTrue(child.returnToParentWorkspace())
        XCTAssertFalse(workshop.collectionShown)
        XCTAssertTrue(workshop.activeEditor === child)
        XCTAssertEqual(child.cameraPresentation, camera.value)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertTrue(editing.hasUnsavedChanges)
        await session.shutdown()
    }

    func testPasteHintsFollowThePlacementDestinationAndExplainUnavailableTargets() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Riverbank")])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let materials = try TestResources.materials()
        let dialogs = WindowDialogs(fileSelection: { _ in fixture.file }) { _, complete in complete(.OK) }
        let session = DocumentSession(options: fixture.session.options, dialogs: dialogs)
        let workshop = session.workshop
        let collection = workshop.collection
        collection.configureSavedCopies(directory: nil)
        session.application.preferences.structureCollection = fixture.root
        let (window, host) = collectionWindow(session, materials: materials)
        defer {
            window.contentView = nil
            window.close()
        }

        func checkHints(_ expected: String) async throws {
            workshop.browseCollection()
            await collection.waitUntilIdle()
            let titles = ["Paste", "Paste file…"]
            await waitForLayout(
                host,
                when: {
                    titles.allSatisfy { self.target($0, in: host)?.accessibilityHelp()?.contains(expected) == true }
                })
            for title in titles {
                let button = try XCTUnwrap(target(title, in: host))
                let help = try XCTUnwrap(button.accessibilityHelp())
                XCTAssertEqual(button.toolTip, help)
                for marker in ["World · ", "Structure · ", "Unavailable:"] {
                    XCTAssertEqual(help.contains(marker), expected.contains(marker), help)
                }
            }
        }

        try await checkHints("Unavailable: Open an active world or structure first")
        workshop.collectionShown = false
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        let root = try XCTUnwrap(session.editing, session.details)
        try await workshop.create(fixture.value, to: fixture.root.appendingPathComponent("Tower.nbt"))
        let isolated = try XCTUnwrap(workshop.activeEditor?.editing)
        try await checkHints("Structure · Tower.nbt")
        workshop.pasteCollectionEntry(try XCTUnwrap(collection.pageEntries.first), revision: collection.revision)
        await workshop.waitUntilReady()
        XCTAssertTrue(isolated.isStamping, isolated.statusModel.fileMessage)
        XCTAssertFalse(root.isStamping)

        workshop.returnToDocument()
        try await checkHints("World · Riverbank")
        workshop.pasteStructureFile()
        await workshop.waitUntilReady()
        XCTAssertTrue(root.isStamping, root.statusModel.fileMessage)
        session.showJigsaw()
        try await checkHints("Unavailable: Jigsaw is view only")
        await session.shutdown()
    }

    func testCollectionLayoutRendersOffscreenWithReadyPreviewsAtCompactAndWideSizes() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        await fixture.open()
        let workshop = fixture.session.workshop
        let collection = workshop.collection
        let folder = fixture.root.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bytes = try Data(contentsOf: fixture.file)
        for name in ["A very long castle name that must truncate", "Village gate", "Café tower", "House", "地下室", "Temple"] {
            try bytes.write(to: folder.appendingPathComponent(name + ".nbt"))
        }
        workshop.collection.configureSavedCopies(directory: nil)
        workshop.browseCollection()
        collection.load(folder)
        await collection.waitUntilIdle()
        let materials = try TestResources.materials()
        let page = collection.pageEntries
        let first = try XCTUnwrap(page.first)
        collection.refresh()
        XCTAssertTrue(collection.loading)
        XCTAssertEqual(collection.pageEntries, page)
        XCTAssertFalse(collection.accepts(first, revision: collection.revision))
        await collection.waitUntilIdle()
        XCTAssertTrue(collection.accepts(first, revision: collection.revision))
        let tile = NSHostingView(
            rootView: StructureCollectionTile(
                entry: first, collection: collection, pictures: CollectionPictureCache(), disabled: false, pasteTarget: CollectionPasteTarget(fixture.session),
                open: {}, paste: {}
            ).frame(width: 172).hoverHints())
        tile.frame.size = NSSize(width: 172, height: 280)
        await waitForLayout(tile)
        XCTAssertNil(collection.previews[first.id])
        let placeholderHeight = tile.fittingSize.height
        collection.setMaterials(materials)
        for entry in collection.pageEntries { collection.show(entry.id) }
        await collection.waitUntilIdle()
        XCTAssertNotNil(collection.previews[first.id]?.image)
        await waitForLayout(tile)
        XCTAssertEqual(tile.fittingSize.height, placeholderHeight, accuracy: 0.5)
        collection.mark(CollectionNote(review: .good, inPack: true), for: first.id)
        await collection.waitUntilIdle()
        let second = try XCTUnwrap(collection.pageEntries.dropFirst().first)
        collection.mark(CollectionNote(review: .needsFix), for: second.id)
        await collection.waitUntilIdle()
        for width in [CGFloat(576), CGFloat(1080)] {
            let bitmap = try snapshot(StructureCollectionPanel(session: fixture.session, materials: materials), width: width)
            XCTAssertGreaterThanOrEqual(bitmap.pixelsWide, Int(width))
            let scale = CGFloat(bitmap.pixelsWide) / width
            var geometrySamples = 0
            for y in stride(from: 120, to: 330, by: 4) {
                for x in stride(from: 16, to: Int(width) - 16, by: 4) {
                    if let color = bitmap.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale))?.usingColorSpace(.sRGB),
                        color.redComponent > 0.15, color.redComponent < 0.8,
                        abs(color.redComponent - color.greenComponent) < 0.025, abs(color.redComponent - color.blueComponent) < 0.025
                    {
                        geometrySamples += 1
                    }
                }
            }
            XCTAssertGreaterThan(geometrySamples, 100, "Ready stone geometry must be visible inside the grid")
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("structure-collection-\(Int(width)).png"))
            }
        }
        workshop.collectionShown = false
        await fixture.session.shutdown()
    }

    func testCollectionPageStartsAtTopAndRefreshingThePagePreservesItsScroll() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        await fixture.open()
        let workshop = fixture.session.workshop
        let collection = workshop.collection
        let folder = fixture.root.appendingPathComponent("Paged structures")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try Data(contentsOf: fixture.file)
        for index in 0..<(StructureCollection.pageSize + 18) {
            let name = String(format: "Structure-%03d.nbt", index)
            try data.write(to: folder.appendingPathComponent(name))
        }
        collection.configureSavedCopies(directory: nil)
        workshop.browseCollection()
        collection.load(folder)
        await collection.waitUntilIdle()
        XCTAssertEqual(collection.pageCount, 2)
        let (window, host) = collectionWindow(fixture.session, materials: try TestResources.materials())
        defer {
            window.contentView = nil
            window.close()
        }
        func target(_ title: String) -> HoverHintTarget? {
            self.target(title, in: host)
        }
        func scroll(_ view: NSScrollView, down distance: CGFloat) {
            let clip = view.contentView
            let direction: CGFloat = clip.isFlipped ? 1 : -1
            let bounds = clip.bounds.offsetBy(dx: 0, dy: direction * distance)
            clip.scroll(to: bounds.origin)
            view.reflectScrolledClipView(clip)
        }

        let first = try XCTUnwrap(collection.pageEntries.first)
        await waitForLayout(host, when: { target("Open " + first.name)?.enclosingScrollView != nil })
        let firstScroll = try XCTUnwrap(target("Open " + first.name)?.enclosingScrollView)
        XCTAssertNotNil(target("Next page"))
        for (title, symbol) in [("Paste file…", CommandIcon.paste.symbol), ("Save clipboard…", CommandIcon.save.symbol)] {
            let button = try XCTUnwrap(target(title))
            let ideal = NSHostingView(rootView: TextActionButton(title, symbol: symbol, detail: "") {}.font(Appearance.body).fixedSize())
            let frame = button.convert(button.bounds, to: host)
            XCTAssertTrue(host.bounds.insetBy(dx: -1, dy: -1).contains(frame), title)
            XCTAssertGreaterThanOrEqual(frame.width, ideal.fittingSize.width - 1, title)
        }
        let start = firstScroll.contentView.bounds.minY
        scroll(firstScroll, down: try XCTUnwrap(firstScroll.documentView).bounds.height)
        await waitForLayout(host)
        XCTAssertGreaterThan(
            abs(firstScroll.contentView.bounds.minY - start), 100,
            "First page clip \(firstScroll.contentView.bounds), document \(firstScroll.documentView?.bounds ?? .zero)")

        collection.page(collection.pageIndex + 1)
        let second = try XCTUnwrap(collection.pageEntries.first)
        await waitForLayout(host, when: { target("Open " + second.name)?.enclosingScrollView != nil })
        let topCard = try XCTUnwrap(target("Open " + second.name))
        let secondScroll = try XCTUnwrap(topCard.enclosingScrollView)
        let visible = secondScroll.contentView.convert(secondScroll.contentView.bounds, to: host)
        XCTAssertEqual(secondScroll.contentView.bounds.minY, start, accuracy: 0.5)
        XCTAssertTrue(visible.insetBy(dx: -1, dy: -1).contains(topCard.convert(topCard.bounds, to: host)))
        scroll(secondScroll, down: 80)
        await waitForLayout(host)
        let offset = secondScroll.contentView.bounds.minY
        XCTAssertGreaterThan(
            abs(offset - start), 48,
            "Second page clip \(secondScroll.contentView.bounds), document \(secondScroll.documentView?.bounds ?? .zero)")

        collection.refresh()
        await collection.waitUntilIdle()
        await waitForLayout(host, when: { target("Open " + second.name)?.enclosingScrollView != nil })
        let refreshedScroll = try XCTUnwrap(target("Open " + second.name)?.enclosingScrollView)
        XCTAssertEqual(collection.pageIndex, 1)
        XCTAssertEqual(refreshedScroll.contentView.bounds.minY, offset, accuracy: 0.5)
        let viewportHeight = refreshedScroll.contentView.bounds.height

        collection.query = "structure-000"
        await waitForLayout(host, when: { target("Open " + first.name)?.enclosingScrollView != nil && target("Next page") == nil })
        let singlePage = try XCTUnwrap(target("Open " + first.name)?.enclosingScrollView)
        XCTAssertEqual(collection.matches.count, 1)
        XCTAssertNil(target("Previous page"))
        XCTAssertEqual(singlePage.contentView.bounds.height, viewportHeight, accuracy: 0.5)
        workshop.collectionShown = false
        await fixture.session.shutdown()
    }

    private func collectionWindow(_ session: DocumentSession, materials: MaterialLibrary) -> (NSWindow, NSView) {
        let size = CGSize(width: 576, height: 460)
        let host = NSHostingView(rootView: StructureCollectionPanel(session: session, materials: materials).frame(width: size.width, height: size.height))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        XCTAssertFalse(window.isVisible)
        return (window, host)
    }

    private func target(_ title: String, in view: NSView) -> HoverHintTarget? {
        if let hint = view as? HoverHintTarget, hint.accessibilityHelp()?.hasPrefix(title + "\n") == true { return hint }
        for child in view.subviews {
            if let match = target(title, in: child) { return match }
        }
        return nil
    }

    private func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private func snapshot<V: View>(_ view: V, width: CGFloat) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view.frame(width: width, height: 720).preferredColorScheme(.light))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(x: 0, y: 0, width: width, height: 720)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    private func invoke(_ item: NSMenuItem) throws {
        let target = try XCTUnwrap(item.target as? NSObject)
        let action = try XCTUnwrap(item.action)
        _ = target.perform(action)
    }
}
