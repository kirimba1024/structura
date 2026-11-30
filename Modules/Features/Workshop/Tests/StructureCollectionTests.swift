import Assets
import Concurrency
import CryptoKit
import Darwin
import Formats
import Foundation
import Meshing
import Synchronization
import TestSupport
import Workshop
import WorldModel
import XCTest

@MainActor final class StructureCollectionIndexTests: XCTestCase {
    func testHundredAndThousandEntriesAreIndexedWithoutDecodingAndSourcesStayUntouched() throws {
        for count in [100, 1000] {
            let fixture = try CollectionFixture(count: count, valid: false)
            defer { fixture.remove() }
            let hidden = fixture.folder.appendingPathComponent(".hidden")
            try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
            try Data("hidden".utf8).write(to: hidden.appendingPathComponent("hidden.nbt"))
            try Data("unrelated".utf8).write(to: fixture.folder.appendingPathComponent("readme.txt"))
            let external = fixture.root.appendingPathComponent("outside")
            try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
            try Data("external".utf8).write(to: external.appendingPathComponent("outside.nbt"))
            try FileManager.default.createSymbolicLink(at: fixture.folder.appendingPathComponent("linked"), withDestinationURL: external)
            let before = try fixture.sourceDigests()
            let start = ContinuousClock.now
            let listing = try StructureCollectionIndex.scan(fixture.folder)
            let duration = start.duration(to: .now)
            XCTAssertEqual(listing.entries.count, count)
            XCTAssertFalse(listing.limited)
            XCTAssertTrue(listing.issues.isEmpty, listing.issues.prefix(3).joined(separator: "; "))
            XCTAssertTrue(listing.entries.contains { $0.id == "group-0/structure-0000.NBT" })
            XCTAssertEqual(listing.matching(query: "GROUP-0 0000", filter: .all, format: "nbt", order: .name, notes: [:]).count, 1)
            XCTAssertEqual(listing.matching(query: "", filter: .all, format: "schem", order: .name, notes: [:]).count, 0)
            let first = try XCTUnwrap(listing.entries.first)
            let notes = [first.id: CollectionNote(review: .good, inPack: true)]
            XCTAssertEqual(listing.matching(query: "", filter: .good, format: "", order: .name, notes: notes).map(\.id), [first.id])
            XCTAssertEqual(listing.matching(query: "", filter: .inPack, format: "", order: .name, notes: notes).map(\.id), [first.id])
            XCTAssertEqual(listing.matching(query: "", filter: .unreviewed, format: "", order: .name, notes: notes).count, count - 1)
            XCTAssertEqual(try fixture.sourceDigests(), before)
            print("CAT28-01 metadata scan \(count): \(duration), no structure decoding")
        }
    }

    func testNotesSurviveReopeningAndIdenticalNamesInDifferentFoldersRemainIndependent() throws {
        let fixture = try CollectionFixture(count: 1)
        defer { fixture.remove() }
        let store = CollectionNotesStore(directory: fixture.notes)
        let empty = try store.load(fixture.folder)
        let notes = Dictionary(
            uniqueKeysWithValues: (0..<1000).map {
                (
                    "nested/" + String(repeating: "long-name-", count: 12) + "\($0).schematic",
                    CollectionNote(review: $0.isMultiple(of: 2) ? .good : .needsFix, inPack: $0.isMultiple(of: 3))
                )
            })
        let before = try fixture.sourceDigests()
        let saved = try store.save(notes, root: fixture.folder, expected: empty)
        XCTAssertEqual(saved.notes, notes)
        let fresh = CollectionNotesStore(directory: fixture.notes)
        XCTAssertEqual(try fresh.load(fixture.folder).notes, notes)
        let second = fixture.root.appendingPathComponent("second")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        XCTAssertTrue(try fresh.load(second).notes.isEmpty)
        XCTAssertNotEqual(store.location(for: fixture.folder), store.location(for: second))
        XCTAssertEqual(try fixture.sourceDigests(), before)
    }

    func testCorruptFutureAndExternallyChangedNotesAreNeverOverwritten() throws {
        let fixture = try CollectionFixture(count: 1)
        defer { fixture.remove() }
        let store = CollectionNotesStore(directory: fixture.notes)
        let empty = try store.load(fixture.folder)
        let file = try XCTUnwrap(store.location(for: fixture.folder))
        try FileManager.default.createDirectory(at: fixture.notes, withIntermediateDirectories: true)
        for data in [
            Data("broken".utf8), Data(#"{"version":2,"notes":{},"future":"keep"}"#.utf8),
            Data(#"{"version":1,"notes":{"x.nbt":{"review":"future","inPack":true}}}"#.utf8),
            Data(#"{"version":1,"notes":{},"extra":"keep"}"#.utf8),
            Data(#"{"version":1,"notes":{"x.nbt":{"review":"good","inPack":false,"extra":"keep"}}}"#.utf8),
        ] {
            try data.write(to: file)
            XCTAssertThrowsError(try store.load(fixture.folder))
            XCTAssertThrowsError(try store.save(["x.nbt": CollectionNote(review: .good)], root: fixture.folder, expected: empty))
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
        try FileManager.default.removeItem(at: file)
        let saved = try store.save(["x.nbt": CollectionNote(review: .good)], root: fixture.folder, expected: empty)
        let external = Data(#"{"version":1,"notes":{"x.nbt":{"review":"needsFix","inPack":true}}}"#.utf8)
        try external.write(to: file)
        XCTAssertThrowsError(try store.save([:], root: fixture.folder, expected: saved))
        XCTAssertEqual(try Data(contentsOf: file), external)
    }

    func testScanCancellationIsExplicitAndAFileIsNotAnEmptyCollection() throws {
        let fixture = try CollectionFixture(count: 4)
        defer { fixture.remove() }
        XCTAssertThrowsError(try StructureCollectionIndex.scan(fixture.files[0]))
        XCTAssertThrowsError(try StructureCollectionIndex.scan(fixture.folder) { throw CancellationError() }) { XCTAssertTrue($0 is CancellationError) }
    }

    func testTemporaryMarksSurviveReloadAndRejectAStaleWriterWithoutWritingFiles() throws {
        let fixture = try CollectionFixture(count: 1)
        defer { fixture.remove() }
        let store = CollectionNotesStore(directory: nil)
        let empty = try store.load(fixture.folder)
        let note = CollectionNote(review: .needsFix, inPack: true)
        _ = try store.save(["x.nbt": note], root: fixture.folder, expected: empty)
        XCTAssertEqual(try store.load(fixture.folder).notes["x.nbt"], note)
        XCTAssertThrowsError(try store.save([:], root: fixture.folder, expected: empty))
        XCTAssertEqual(try store.load(fixture.folder).notes["x.nbt"], note)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.notes.path))
    }

    func testConcurrentStoresCheckForConflictsUnderTheSameFileLock() async throws {
        let fixture = try CollectionFixture(count: 1)
        defer { fixture.remove() }
        let store = CollectionNotesStore(directory: fixture.notes)
        let base = ["base.nbt": CollectionNote(review: .good)]
        let snapshot = try store.save(base, root: fixture.folder, expected: store.load(fixture.folder))
        let file = try XCTUnwrap(store.location(for: fixture.folder))
        let before = try Data(contentsOf: file)
        var lock = Darwin.open(file.path + ".lock", O_RDWR | O_CLOEXEC | O_EXLOCK)
        guard lock >= 0 else { throw WorldError.invalid("Unable to open the notes lock") }
        defer { if lock >= 0 { _ = Darwin.close(lock) } }
        let progress = Mutex((started: 0, finished: 0))
        let jobs = ["first.nbt", "second.nbt"].map { name in
            Task.detached {
                progress.withLock { $0.started += 1 }
                var updated = base
                updated[name] = CollectionNote(review: .needsFix)
                let outcome = Result { try CollectionNotesStore(directory: fixture.notes).save(updated, root: fixture.folder, expected: snapshot) }
                progress.withLock { $0.finished += 1 }
                return outcome
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while progress.withLock({ $0.finished }) < 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(progress.withLock { $0.started }, 2)
        XCTAssertEqual(progress.withLock { $0.finished }, 2)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(Darwin.close(lock), 0)
        lock = -1
        for job in jobs {
            switch await job.value {
            case .success: XCTFail("A busy store wrote marks")
            case .failure(let error): XCTAssertTrue(error is CollectionNotesBusy)
            }
        }
        let saved = try store.save(base.merging(["first.nbt": CollectionNote(review: .needsFix)]) { _, new in new }, root: fixture.folder, expected: snapshot)
        XCTAssertThrowsError(try store.save(base, root: fixture.folder, expected: snapshot))
        XCTAssertEqual(try store.load(fixture.folder).notes, saved.notes)
        let final = try store.load(fixture.folder).notes
        XCTAssertEqual(final.count, 2)
        XCTAssertEqual(final["base.nbt"], base["base.nbt"])
    }
}

@MainActor final class StructureCollectionDemandTests: XCTestCase {
    func testChangingResourceWarningsReusesReadyPictures() async throws {
        let fixture = try CollectionFixture(count: 1)
        defer { fixture.remove() }
        let probe = PreviewProbe()
        let collection = StructureCollection(
            store: CollectionNotesStore(directory: fixture.notes), work: .inventory, loader: probe.render)
        collection.load(fixture.folder)
        await collection.waitUntilIdle()
        let first = warningMaterials(["Missing texture uses a fallback", "Missing texture uses a fallback"])
        collection.setMaterials(first)
        let entry = try XCTUnwrap(collection.pageEntries.first)
        collection.show(entry.id)
        await collection.waitUntilIdle()
        let thumbnail = try XCTUnwrap(collection.previews[entry.id])
        XCTAssertNotNil(thumbnail.image)
        XCTAssertEqual(probe.calls, 1)
        collection.setMaterials(first)
        let updated = warningMaterials(["Missing texture uses a fallback", "Native surface rules are unavailable"])
        XCTAssertEqual(first.fingerprint, updated.fingerprint)
        XCTAssertNotEqual(first.identity, updated.identity)
        collection.setMaterials(updated)
        collection.show(entry.id)
        await collection.waitUntilIdle()
        XCTAssertEqual(probe.calls, 1)
        XCTAssertEqual(collection.previews[entry.id]?.id, thumbnail.id)
        collection.suspend()
    }

    func testPagingAndFilteringRejectLatePicturesFromThePreviousPage() async throws {
        let fixture = try CollectionFixture(count: 121)
        defer { fixture.remove() }
        let gate = DispatchSemaphore(value: 0)
        let calls = Mutex<[String]>([])
        let collection = StructureCollection(
            store: CollectionNotesStore(directory: fixture.notes), work: .inventory,
            loader: { entry, _, _ in
                calls.withLock { $0.append(entry.id) }
                if calls.withLock({ $0.count }) == 1 { _ = gate.wait(timeout: .now() + 3) }
                return CollectionThumbnail(image: nil, size: SIMD3(1, 1, 1))
            })
        collection.setMaterials(try TestResources.materials())
        collection.load(fixture.folder)
        await collection.waitUntilIdle()
        let old = try XCTUnwrap(collection.pageEntries.first)
        collection.show(old.id)
        try await waitFor { calls.withLock { !$0.isEmpty } }
        collection.page(1)
        collection.show(old.id)
        let next = try XCTUnwrap(collection.pageEntries.first)
        collection.show(next.id)
        gate.signal()
        await collection.waitUntilIdle()
        XCTAssertEqual(calls.withLock { $0 }, [old.id, next.id])
        XCTAssertNil(collection.previews[old.id])
        XCTAssertNotNil(collection.previews[next.id])
        collection.query = old.name
        collection.show(next.id)
        collection.show(old.id)
        await collection.waitUntilIdle()
        XCTAssertEqual(calls.withLock { $0 }, [old.id, next.id, old.id])
        XCTAssertNotNil(collection.previews[old.id])
        collection.suspend()
    }

    private func warningMaterials(_ issues: [String]) -> MaterialLibrary {
        MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0], resourceIssues: issues)
    }

    func testBusyMarksReleaseTheWorkerKeepDataAndAllowRetry() async throws {
        let fixture = try CollectionFixture(count: 1)
        defer { fixture.remove() }
        let store = CollectionNotesStore(directory: fixture.notes)
        let collection = StructureCollection(store: store, work: .inventory)
        collection.load(fixture.folder)
        await collection.waitUntilIdle()
        let entry = try XCTUnwrap(collection.pageEntries.first)
        let file = try XCTUnwrap(store.location(for: fixture.folder))
        try FileManager.default.createDirectory(at: fixture.notes, withIntermediateDirectories: true)
        let process = Process()
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.arguments = [
            "-c", "import fcntl,sys\nf=open(sys.argv[1], 'a')\nfcntl.flock(f, fcntl.LOCK_EX)\nprint('locked', flush=True)\nsys.stdin.read(1)\n",
            file.path + ".lock",
        ]
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        try process.run()
        defer {
            try? inputPipe.fileHandleForWriting.close()
            process.waitUntilExit()
        }
        XCTAssertEqual(try outputPipe.fileHandleForReading.read(upToCount: 7), Data("locked\n".utf8))
        let note = CollectionNote(review: .needsFix, inPack: true)
        collection.mark(note, for: entry.id)
        await collection.waitUntilIdle()
        XCTAssertFalse(collection.saving)
        XCTAssertTrue(collection.canMark)
        XCTAssertTrue(collection.marksAvailable)
        XCTAssertTrue(collection.canFilterByReview)
        XCTAssertFalse(collection.notesFailure.isEmpty)
        XCTAssertTrue(collection.notes.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let input = try await WorkPool.inventory.run { 42 }
        XCTAssertEqual(input, 42)
        try inputPipe.fileHandleForWriting.write(contentsOf: Data([10]))
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        collection.mark(note, for: entry.id)
        await collection.waitUntilIdle()
        XCTAssertTrue(collection.notesFailure.isEmpty)
        XCTAssertEqual(collection.note(for: entry.id), note)
        XCTAssertEqual(try store.load(fixture.folder).notes[entry.id], note)
    }

    func testThousandEntrySearchAndPagingOnlyDecodeDemandedCardsAndBoundTheCache() async throws {
        let fixture = try CollectionFixture(count: 1000)
        defer { fixture.remove() }
        let probe = PreviewProbe()
        let collection = StructureCollection(store: CollectionNotesStore(directory: fixture.notes), work: .inventory, loader: probe.render)
        collection.load(fixture.folder)
        await collection.waitUntilIdle()
        XCTAssertEqual(collection.matches.count, 1000)
        XCTAssertEqual(collection.pageCount, 17)
        XCTAssertEqual(probe.calls, 0)
        XCTAssertTrue(collection.previews.isEmpty)
        collection.setMaterials(try TestResources.materials())
        for entry in try XCTUnwrap(collection.listing).entries { collection.show(entry.id) }
        XCTAssertLessThanOrEqual(collection.pendingPreviewCount, 60)
        await collection.waitUntilIdle()
        XCTAssertEqual(probe.calls, 60)
        XCTAssertEqual(probe.peak, 1)
        XCTAssertEqual(collection.previews.count, 60)
        let first = try XCTUnwrap(collection.pageEntries.first)
        collection.hide(first.id)
        collection.show(first.id)
        await collection.waitUntilIdle()
        XCTAssertEqual(probe.calls, 60)
        collection.page(1)
        for entry in collection.pageEntries { collection.show(entry.id) }
        await collection.waitUntilIdle()
        XCTAssertEqual(probe.calls, 120)
        XCTAssertEqual(collection.previews.count, 64)
        XCTAssertEqual(collection.cachedPixelBytes, 64 * 128 * 128 * 4)
        let start = ContinuousClock.now
        collection.query = "group-0 0000"
        print("CAT28-01 filter 1000: \(start.duration(to: .now))")
        XCTAssertEqual(collection.matches.map(\.id), ["group-0/structure-0000.NBT"])
        XCTAssertEqual(collection.pageIndex, 0)
        collection.mark(CollectionNote(review: .needsFix, inPack: true), for: first.id)
        await collection.waitUntilIdle()
        collection.query = ""
        collection.filter = .needsFix
        XCTAssertEqual(collection.matches.map(\.id), [first.id])
        collection.filter = .inPack
        XCTAssertEqual(collection.matches.map(\.id), [first.id])
        XCTAssertEqual(probe.calls, 120)
        XCTAssertEqual(try CollectionNotesStore(directory: fixture.notes).load(fixture.folder).notes[first.id], CollectionNote(review: .needsFix, inPack: true))
        collection.suspend()
    }

    func testReturningToTheSamePageRerendersOnlyChangedFilesAndResources() async throws {
        let fixture = try CollectionFixture(count: 123)
        defer { fixture.remove() }
        let file = fixture.files[60]
        let root = try StructureFormat.root(CollectionFixture.value, spongeVersion: nil)
        guard case .compound(var changedRoot) = root else { throw WorldError.invalid("Invalid collection test structure") }
        let changedVersion = CollectionFixture.value.dataVersion + 1
        changedRoot["DataVersion"] = .int(Int32(changedVersion))
        let original = try NBTWriter.encode(root)
        let replacement = try NBTWriter.encode(.compound(changedRoot))
        XCTAssertEqual(original.count, replacement.count)
        let date = Date(timeIntervalSince1970: 1_760_000_000)
        try original.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let calls = Mutex<[String]>([])
        let collection = StructureCollection(
            store: CollectionNotesStore(directory: fixture.notes), work: .inventory,
            loader: { entry, materials, check in
                calls.withLock { $0.append(entry.id) }
                return try StructureCollectionPreview.render(entry, materials, check)
            })
        defer { collection.suspend() }
        collection.setMaterials(try TestResources.materials())
        collection.load(fixture.folder)
        await collection.waitUntilIdle()
        collection.page(1)
        let page = Array(collection.pageEntries.prefix(3))
        let changed = try XCTUnwrap(page.first)
        let retained = try XCTUnwrap(page.dropFirst().first)
        let removed = try XCTUnwrap(page.last)
        XCTAssertEqual(changed.file, file)
        for entry in page { collection.show(entry.id) }
        await collection.waitUntilIdle()
        let firstPictures = collection.previews.mapValues(\.id)
        XCTAssertEqual(calls.withLock { $0 }, page.map(\.id))
        XCTAssertNotNil(collection.previews[changed.id]?.image)
        let revision = collection.revision

        collection.suspend()
        collection.load(fixture.folder)
        XCTAssertEqual(collection.previews.mapValues(\.id), firstPictures)
        for entry in page { collection.show(entry.id) }
        await collection.waitUntilIdle()
        XCTAssertEqual(collection.pageIndex, 1)
        XCTAssertEqual(collection.previews.mapValues(\.id), firstPictures)
        XCTAssertEqual(calls.withLock { $0 }, page.map(\.id))
        XCTAssertFalse(collection.accepts(changed, revision: revision))
        XCTAssertTrue(collection.accepts(changed, revision: collection.revision))

        try replacement.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        try FileManager.default.removeItem(at: removed.file)
        collection.refresh()
        await collection.waitUntilIdle()
        let current = try XCTUnwrap(collection.pageEntries.first)
        XCTAssertEqual(current.id, changed.id)
        XCTAssertEqual(current.bytes, changed.bytes)
        XCTAssertEqual(current.modified, changed.modified)
        XCTAssertFalse(collection.accepts(changed, revision: collection.revision))
        XCTAssertTrue(collection.accepts(current, revision: collection.revision))
        XCTAssertEqual(collection.previews[changed.id]?.sourceDataVersion, changedVersion)
        XCTAssertNotEqual(collection.previews[changed.id]?.id, firstPictures[changed.id])
        XCTAssertEqual(collection.previews[retained.id]?.id, firstPictures[retained.id])
        XCTAssertNil(collection.previews[removed.id])
        XCTAssertEqual(calls.withLock { $0 }, page.map(\.id) + [changed.id])

        collection.setMaterials(warningMaterials([]))
        await collection.waitUntilIdle()
        XCTAssertNotEqual(collection.previews[retained.id]?.id, firstPictures[retained.id])
        XCTAssertEqual(calls.withLock { $0 }, page.map(\.id) + [changed.id, changed.id, retained.id])
    }

    func testSwitchingFoldersRejectsLateThumbnailsAndRefreshKeepsFiltersAndPage() async throws {
        let first = try CollectionFixture(count: 121)
        let second = try CollectionFixture(count: 121)
        defer {
            first.remove()
            second.remove()
        }
        let gate = DispatchSemaphore(value: 0)
        let calls = Mutex<[String]>([])
        let firstRoot = first.folder.path
        let collection = StructureCollection(
            store: CollectionNotesStore(directory: first.notes), work: .inventory,
            loader: { entry, _, _ in
                calls.withLock { $0.append(entry.file.path) }
                if entry.file.path.hasPrefix(firstRoot + "/") { _ = gate.wait(timeout: .now() + 3) }
                return CollectionThumbnail(image: nil, size: SIMD3(1, 1, 1), note: entry.file.path)
            })
        collection.setMaterials(try TestResources.materials())
        collection.load(first.folder)
        await collection.waitUntilIdle()
        let id = try XCTUnwrap(collection.pageEntries.first?.id)
        collection.show(id)
        try await waitFor { calls.withLock { !$0.isEmpty } }
        collection.load(second.folder)
        gate.signal()
        await collection.waitUntilIdle()
        XCTAssertEqual(collection.listing?.root, second.folder)
        XCTAssertTrue(collection.previews.isEmpty)
        collection.show(id)
        await collection.waitUntilIdle()
        XCTAssertTrue(try XCTUnwrap(collection.previews[id]).message.hasPrefix(second.folder.path + "/"))
        collection.query = "structure"
        collection.page(1)
        let revision = collection.revision
        let page = collection.pageEntries
        collection.refresh()
        XCTAssertTrue(collection.loading)
        XCTAssertEqual(collection.pageEntries, page)
        XCTAssertFalse(collection.accepts(try XCTUnwrap(page.first), revision: collection.revision))
        await collection.waitUntilIdle()
        XCTAssertEqual(collection.query, "structure")
        XCTAssertEqual(collection.pageIndex, 1)
        XCTAssertNotEqual(collection.revision, revision)
        XCTAssertTrue(collection.previews.isEmpty)
        collection.suspend()
    }

    func testBadFilesAndUnavailableNotesRemainVisibleAndFailedFolderCannotReusePreviousMarks() async throws {
        let fixture = try CollectionFixture(count: 1, valid: false)
        defer { fixture.remove() }
        var issues: [String] = []
        let store = CollectionNotesStore(directory: fixture.notes)
        let file = try XCTUnwrap(store.location(for: fixture.folder))
        try FileManager.default.createDirectory(at: fixture.notes, withIntermediateDirectories: true)
        let corrupt = Data("not notes".utf8)
        try corrupt.write(to: file)
        let collection = StructureCollection(store: store, work: .inventory, report: { issues.append($0) })
        collection.load(fixture.folder)
        await collection.waitUntilIdle()
        XCTAssertEqual(collection.matches.count, 1)
        XCTAssertFalse(collection.canMark)
        XCTAssertFalse(collection.marksAvailable)
        XCTAssertFalse(collection.canFilterByReview)
        XCTAssertFalse(collection.notesFailure.isEmpty)
        collection.mark(CollectionNote(review: .good), for: try XCTUnwrap(collection.matches.first).id)
        await collection.waitUntilIdle()
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
        collection.setMaterials(try TestResources.materials())
        let id = try XCTUnwrap(collection.matches.first).id
        collection.show(id)
        await collection.waitUntilIdle()
        XCTAssertNil(try XCTUnwrap(collection.previews[id]).image)
        XCTAssertFalse(try XCTUnwrap(collection.previews[id]).message.isEmpty)
        XCTAssertTrue(issues.contains { $0.hasPrefix(id + ":") })
        let previous = try XCTUnwrap(collection.listing?.entries.first)
        let revision = collection.revision
        collection.load(fixture.root.appendingPathComponent("missing"))
        XCTAssertNotEqual(collection.revision, revision)
        XCTAssertFalse(collection.accepts(previous, revision: revision))
        collection.mark(CollectionNote(review: .good), for: previous.id)
        await collection.waitUntilIdle()
        XCTAssertNil(collection.listing)
        XCTAssertTrue(collection.matches.isEmpty)
        XCTAssertFalse(collection.canMark)
        XCTAssertFalse(collection.failure.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
        collection.load(fixture.folder)
        collection.suspend()
        await collection.waitUntilIdle()
        XCTAssertNil(collection.listing)
        XCTAssertFalse(collection.accepts(previous, revision: revision))
        collection.suspend()
    }

    private func waitFor(_ predicate: @Sendable () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(2))
        while !predicate() {
            guard ContinuousClock.now < end else { throw WorldError.invalid("Preview worker did not start") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

final class StructureCollectionPreviewTests: XCTestCase {
    func testSupportedFormatsHaveStaticTexturedPreviewsWithoutChangingTheirBytes() throws {
        let fixture = try CollectionFixture(count: 0)
        defer { fixture.remove() }
        let value = CollectionFixture.value
        let materials = try TestResources.materials()
        for format in StructureFormat.extensions {
            let file = fixture.folder.appendingPathComponent("sample." + format)
            try StructureFormat.write(value, to: file)
            let before = try Data(contentsOf: file)
            let entry = CollectionEntry(id: file.lastPathComponent, file: file, bytes: before.count, modified: nil)
            let preview = try StructureCollectionPreview.render(entry, materials, {})
            XCTAssertEqual(preview.size, value.size, format)
            if ["nbt", "snbt", "schem", "litematic"].contains(format) {
                XCTAssertEqual(preview.sourceDataVersion, 3955, format)
            } else {
                XCTAssertNil(preview.sourceDataVersion, format)
            }
            let image = try XCTUnwrap(preview.image)
            XCTAssertEqual(image.width, 128)
            XCTAssertEqual(image.height, 128)
            XCTAssertTrue(stride(from: 3, to: image.pixels.count, by: 4).contains { image.pixels[$0] > 0 }, format)
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
        let legacy = fixture.folder.appendingPathComponent("unversioned.schematic")
        try StructureFormat.write(value, to: legacy)
        XCTAssertGreaterThan(try StructureFormat.read(legacy).dataVersion, 0)
        XCTAssertNil(
            try StructureCollectionPreview.render(CollectionEntry(id: "unversioned.schematic", file: legacy, bytes: 0, modified: nil), materials, {})
                .sourceDataVersion)
    }

    func testHugeHeadersAndOversizedFilesRefusePreviewBeforeAllocatingTheirVolume() throws {
        let fixture = try CollectionFixture(count: 0)
        defer { fixture.remove() }
        let file = fixture.folder.appendingPathComponent("huge.nbt")
        let root: NBT = .compound([
            "DataVersion": .int(3955), "size": .list(type: 3, [.int(2048), .int(2048), .int(2048)]),
            "palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])]), "blocks": .list(type: 10, []),
        ])
        try StructureFormat.writeRoot(root, to: file)
        let entry = CollectionEntry(id: "huge.nbt", file: file, bytes: 0, modified: nil)
        let materials = try TestResources.materials()
        XCTAssertThrowsError(try StructureCollectionPreview.render(entry, materials, {}))
        XCTAssertThrowsError(try StructureCollectionPreview.render(entry, materials, { throw CancellationError() })) { XCTAssertTrue($0 is CancellationError) }
        let previewHeavy: NBT = .compound([
            "DataVersion": .int(3955), "size": .list(type: 3, [.int(128), .int(128), .int(128)]),
            "palette": .list(type: 10, [.compound(["Name": .string("minecraft:air")])]), "blocks": .list(type: 10, []),
        ])
        try StructureFormat.writeRoot(previewHeavy, to: file)
        XCTAssertThrowsError(try StructureCollectionPreview.render(entry, materials, {})) {
            XCTAssertTrue($0.localizedDescription.contains("1,048,576"))
        }
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(StructureCollectionPreview.fileLimit + 1))
        try handle.close()
        XCTAssertThrowsError(try StructureCollectionPreview.render(entry, materials, {})) {
            XCTAssertTrue($0.localizedDescription.contains("8 MiB"))
        }
        let stretched: NBT = .compound([
            "DataVersion": .int(3955), "size": .list(type: 3, [.int(1_048_576), .int(1), .int(1)]),
            "palette": .list(type: 10, [.compound(["Name": .string("minecraft:air")])]), "blocks": .list(type: 10, []),
        ])
        try StructureFormat.writeRoot(stretched, to: file)
        XCTAssertThrowsError(try StructureCollectionPreview.render(entry, materials, {})) {
            XCTAssertTrue($0.localizedDescription.contains("sections"))
        }
    }

    func testSmallCompressedFileCannotInflatePastThePreviewBudget() throws {
        let fixture = try CollectionFixture(count: 0)
        defer { fixture.remove() }
        let file = fixture.folder.appendingPathComponent("compressed.nbt")
        let root: NBT = .compound([
            "DataVersion": .int(3955), "size": .list(type: 3, [.int(1), .int(1), .int(1)]),
            "palette": .list(type: 10, [.compound(["Name": .string("minecraft:air")])]), "blocks": .list(type: 10, []),
            "ForeignBlob": .list(type: 7, Array(repeating: .bytes(Data(repeating: 0, count: 8 << 20)), count: 5)),
        ])
        try StructureFormat.writeRoot(root, to: file)
        let bytes = try Data(contentsOf: file)
        XCTAssertLessThan(bytes.count, StructureCollectionPreview.fileLimit)
        let entry = CollectionEntry(id: "compressed.nbt", file: file, bytes: bytes.count, modified: nil)
        XCTAssertThrowsError(try StructureCollectionPreview.render(entry, try TestResources.materials(), {}))
    }

    func testEntityHeavyTinyStructuresRefuseBeforeMeshingIncludingPassengers() throws {
        let fixture = try CollectionFixture(count: 0)
        defer { fixture.remove() }
        let materials = try TestResources.materials()
        func entity(_ index: Int) -> NBT {
            .compound([
                "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, Int32(index)]),
                "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            ])
        }
        let many = (0..<65).map(entity)
        var vehicle = entity(100)
        if case .compound(var fields) = vehicle {
            fields["Passengers"] = .list(type: 10, Array(many.prefix(64)))
            vehicle = .compound(fields)
        }
        for (index, entities) in [many, [vehicle]].enumerated() {
            let file = fixture.folder.appendingPathComponent("crowded-\(index).nbt")
            let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [BlockState.air], indices: [0], objects: [], entities: entities)
            try StructureFormat.write(value, to: file)
            let entry = CollectionEntry(id: file.lastPathComponent, file: file, bytes: 0, modified: nil)
            XCTAssertThrowsError(try StructureCollectionPreview.render(entry, materials, {})) {
                XCTAssertTrue($0.localizedDescription.contains("64 entities"), $0.localizedDescription)
            }
        }
    }

    func testThumbnailFaceBudgetRefusesLargeGeometryAndDefaultMeshContractStaysAvailable() throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let materials = try TestResources.materials()
        XCTAssertThrowsError(try SurfaceMesh.build(value, materials: materials, maximumFaces: 5))
        XCTAssertEqual(try SurfaceMesh.build(value, materials: materials, maximumFaces: 6).faces.count, 6)
        XCTAssertEqual(try SurfaceMesh.build(value, materials: materials).faces.count, 6)
    }
}

private struct CollectionFixture: Sendable {
    let root: URL
    var folder: URL { root.appendingPathComponent("Collection") }
    var notes: URL { root.appendingPathComponent("Notes") }
    let files: [URL]
    static var value: BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 2, 2), palette: [BlockState.air, BlockState(name: "minecraft:stone", properties: [:])],
            indices: [1, 1, 1, 1, 0, 1, 0, 1, 0, 0, 0, 0], objects: [])
    }
    init(count: Int, valid: Bool = true) throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Structura-CollectionTests-" + UUID().uuidString)
        let folder = root.appendingPathComponent("Collection")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bytes = valid ? try StructureFormat.encodedRoot(StructureFormat.root(Self.value, spongeVersion: nil), format: .nbt) : Data("not NBT".utf8)
        var files: [URL] = []
        for i in 0..<count {
            let group = folder.appendingPathComponent("group-\(i%10)")
            try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
            let file = group.appendingPathComponent(String(format: "structure-%04d.%@", i, i == 0 ? "NBT" : "nbt"))
            try bytes.write(to: file)
            files.append(file)
        }
        self.files = files
    }
    func sourceDigests() throws -> [Data] { try files.map { Data(SHA256.hash(data: try Data(contentsOf: $0))) } }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

private final class PreviewProbe: Sendable {
    private struct State {
        var calls = 0
        var active = 0
        var peak = 0
    }
    private let state = Mutex(State())
    var calls: Int { state.withLock { $0.calls } }
    var peak: Int { state.withLock { $0.peak } }
    func render(_ entry: CollectionEntry, _ materials: MaterialLibrary, _ check: @Sendable () throws -> Void) throws -> CollectionThumbnail {
        state.withLock {
            $0.calls += 1
            $0.active += 1
            $0.peak = max($0.peak, $0.active)
        }
        defer { state.withLock { $0.active -= 1 } }
        try check()
        return CollectionThumbnail(image: RasterImage(width: 128, height: 128, pixels: [UInt8](repeating: 255, count: 128 * 128 * 4)), size: SIMD3(3, 2, 2))
    }
}
