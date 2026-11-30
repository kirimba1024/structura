import AppKit
import Concurrency
import Document
import Editing
import Formats
import Foundation
import Meshing
import Observation
import TestSupport
import Voxel
import Workshop
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class UnifiedLibraryAndShellTests: XCTestCase {
    func testShellKeepsOrClearsTheInnerContainerAndUndoRestoresItsExactDataAfterSave() async throws {
        for immediate in [false, true] {
            for clearInside in [false, true] {
                let fixture = try EditorFeedbackFixture()
                defer { fixture.remove() }
                await fixture.open()
                let editing = try XCTUnwrap(fixture.session.editing)
                let area = BlockSelection(.init(x: 4, y: 0, z: 4), .init(x: 6, y: 2, z: 6))
                let before = try await editing.document.readSelection(area)
                editing.select(area)
                editing.selectionModel.shape = .shell
                editing.materialModel.replacement.clearInside = clearInside
                editing.materialModel.replaceAll = true
                editing.materialModel.replacement.blockIdentifier = "minecraft:gold_block"
                editing.setApplyImmediately(immediate)
                editing.proposeReplacement()
                await editing.waitForAction()
                await editing.previewWork.wait()
                if !immediate {
                    let pending = try await editing.document.readSelection(area)
                    XCTAssertEqual(pending.objects, before.objects)
                    XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                    editing.apply()
                    await editing.waitForAction()
                }
                let result = try await editing.document.readSelection(area)
                XCTAssertEqual(result.state(.zero)?.name, "minecraft:gold_block")
                XCTAssertEqual(result.state(.init(x: 1, y: 1, z: 1))?.name, clearInside ? "minecraft:air" : "minecraft:chest")
                XCTAssertEqual(result.objects.count, clearInside ? 0 : 1)
                if !clearInside { XCTAssertEqual(result.objects, before.objects) }
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 1)
                _ = try await editing.document.save()
                editing.materialModel.replacement.clearInside = !clearInside
                editing.undo()
                await editing.waitForAction()
                let restored = try await editing.document.readSelection(area)
                XCTAssertEqual(restored.objects, before.objects)
                XCTAssertEqual(restored.state(.init(x: 1, y: 1, z: 1))?.name, "minecraft:chest")
                XCTAssertEqual(editing.selectionModel.shape, .shell)
                XCTAssertEqual(editing.materialModel.replacement.clearInside, clearInside)
                editing.materialModel.replacement.clearInside = !clearInside
                editing.redo()
                await editing.waitForAction()
                let redone = try await editing.document.readSelection(area)
                XCTAssertEqual(redone.objects, result.objects)
                XCTAssertEqual(editing.materialModel.replacement.clearInside, clearInside)
                if immediate && clearInside {
                    let point = BlockPosition(x: 8, y: 0, z: 2)
                    editing.perform { document, id in
                        try await document.fill(BlockSelection(point, point), with: BlockCatalog.resolve("glass"), id: id)
                    }
                    await editing.waitForAction()
                    XCTAssertEqual(editing.statusModel.history.cursor, 2)
                    editing.materialModel.replacement.clearInside = false
                    editing.restoreHistory(to: 0)
                    await editing.waitForAction()
                    XCTAssertEqual(editing.statusModel.history.cursor, 0)
                    XCTAssertTrue(editing.materialModel.replacement.clearInside)
                    editing.materialModel.replacement.clearInside = false
                    editing.restoreHistory(to: 2)
                    await editing.waitForAction()
                    XCTAssertEqual(editing.statusModel.history.cursor, 2)
                    XCTAssertTrue(editing.materialModel.replacement.clearInside)
                }
                await fixture.session.shutdown()
            }
        }
    }

    func testCopyTrimsMarginsWhileMoveKeepsTheOriginalSelectionAndSourceData() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(24, 6, 24), floorHeight: 0)
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let area = BlockSelection(.zero, .init(x: 9, y: 3, z: 9))
        let before = await editing.document.snapshot()
        editing.select(area)
        editing.trimCopyMargins = true
        fixture.session.copySelection()
        await editing.waitForAction()
        let copied = try XCTUnwrap(editing.clipboard)
        XCTAssertEqual(copied.size, SIMD3(4, 1, 4))
        XCTAssertEqual(editing.clipboardOrigin, .init(x: 2, y: 1, z: 2))
        XCTAssertEqual(copied.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(copied.entities?.count, 2)
        fixture.session.copySelection(.move)
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.placement?.clipboard.size, area.dimensions)
        XCTAssertEqual(editing.preview?.placement?.origin, area.lower)
        editing.cancel()
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.session.shutdown()
    }

    func testOneLibraryPastesBothKindsAtTheirAnchorsAndOpensSavedCopiesWithoutChangingSources() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(true)
        let files = fixture.root.appendingPathComponent("structures")
        let saved = fixture.root.appendingPathComponent("saved")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let chest = try BlockCatalog.resolve("chest")
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(3, 1, 1), palette: [chest], indices: [.max, 0, .max],
            objects: [
                BlockEntity(
                    position: .init(x: 1, y: 0, z: 0),
                    data: .compound([
                        "id": .string("minecraft:chest"), "x": .int(1), "y": .int(0), "z": .int(0),
                        "Items": .list(type: 10, []), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
                    ]))
            ])
        let record = FragmentRecord(name: "Saved chest", tags: ["Container", "Exact"], anchor: .init(x: 1, y: 0, z: 0), clipboard: value)
        let copyFile = try FragmentLibrary.save(record, to: saved)
        let file = files.appendingPathComponent("Stone.nbt")
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [try BlockCatalog.resolve("stone")], indices: [0], objects: []), to: file)
        let sourceBytes = try Data(contentsOf: copyFile)
        let fileBytes = try Data(contentsOf: file)
        let collection = session.workshop.collection
        collection.configureSavedCopies(directory: saved, legacy: fixture.root.appendingPathComponent("legacy"))
        collection.load(files)
        await collection.waitUntilIdle()
        for savedCopy in [true, false] {
            session.workshop.browseCollection()
            await collection.waitUntilIdle()
            let entry = try XCTUnwrap(collection.matches.first { ($0.savedCopy != nil) == savedCopy })
            session.workshop.pasteCollectionEntry(entry, revision: collection.revision)
            await session.workshop.waitUntilReady()
            XCTAssertFalse(session.workshop.collectionShown)
            XCTAssertTrue(editing.canPaintStructure, editing.statusModel.fileMessage)
            XCTAssertEqual(editing.clipboardAnchor, savedCopy ? record.anchor : .zero)
            XCTAssertEqual(editing.placement.stamp?.anchor, savedCopy ? record.anchor : .zero)
            let input = try XCTUnwrap(session.workshop.makeLibraryCopyInput())
            XCTAssertEqual(input.name, savedCopy ? record.name : "Stone")
            XCTAssertEqual(input.tags, savedCopy ? "Container, Exact" : "")
            let destination = BlockPosition(x: savedCopy ? 14 : 20, y: 1, z: 3)
            editing.stamp(BlockRay(origin: SIMD3(Double(destination.x) + 0.5, 5, 3.5), direction: SIMD3(0, -1, 0)))
            await editing.placement.waitForStamping()
            await editing.waitForAction()
            let pasted = try await editing.document.readSelection(BlockSelection(destination, destination))
            XCTAssertEqual(pasted.state(.zero)?.name, savedCopy ? "minecraft:chest" : "minecraft:stone")
            if savedCopy { XCTAssertEqual(pasted.objects.first?.data["Foreign"], .long(9_007_199_254_740_993)) }
        }
        let beforeOpen = await editing.document.snapshot()
        session.workshop.browseCollection()
        await collection.waitUntilIdle()
        let entry = try XCTUnwrap(collection.matches.first { $0.savedCopy != nil })
        let clipboardBeforeOpen = try XCTUnwrap(session.application.clipboard)
        session.workshop.openCollectionEntry(entry, revision: collection.revision)
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let opened = try XCTUnwrap(child.editing)
        XCTAssertTrue(opened.isNewStructure)
        XCTAssertEqual(opened.structure?.file.deletingPathExtension().lastPathComponent, record.name)
        XCTAssertEqual(session.application.clipboard?.id, clipboardBeforeOpen.id)
        let input = try XCTUnwrap(session.workshop.makeLibraryCopyInput())
        XCTAssertEqual(input.name, "Stone")
        XCTAssertTrue(input.tags.isEmpty)
        XCTAssertEqual(input.anchor, clipboardBeforeOpen.anchor)
        XCTAssertTrue(input.clipboard.hasSameBlocks(as: clipboardBeforeOpen.value))
        let bounds = try XCTUnwrap(opened.documentBounds)
        let content = try await opened.document.readSelection(bounds)
        XCTAssertEqual(content.objects.first?.data["Foreign"], .long(9_007_199_254_740_993))
        let afterOpen = await editing.document.snapshot()
        XCTAssertEqual(afterOpen.stateDigest, beforeOpen.stateDigest)
        XCTAssertEqual(try Data(contentsOf: copyFile), sourceBytes)
        XCTAssertEqual(try Data(contentsOf: file), fileBytes)
        await session.shutdown()
    }

    func testClosingTheLibraryRejectsALatePasteAndKeepsTheCurrentClipboard() async throws {
        for newerCopy in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let collection = session.workshop.collection
            collection.configureSavedCopies(directory: nil)
            collection.load(fixture.root)
            await collection.waitUntilIdle()
            session.workshop.browseCollection()
            await collection.waitUntilIdle()
            let entry = try XCTUnwrap(collection.matches.first { $0.file == fixture.file })
            let original = BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [try BlockCatalog.resolve("stone")], indices: [0], objects: [])
            let newer = BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [try BlockCatalog.resolve("gold_block")], indices: [0], objects: [])
            editing.retainClipboard(original)
            let before = await editing.document.snapshot()
            let began = expectation(description: "Library read held")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let holding = Task {
                try await editing.files.run {
                    began.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [began], timeout: 5)
            session.workshop.pasteCollectionEntry(entry, revision: collection.revision)
            session.workshop.collectionShown = false
            if newerCopy { editing.retainClipboard(newer) }
            release.signal()
            try await holding.value
            await session.workshop.waitUntilReady()
            XCTAssertEqual(editing.clipboard?.palette, newerCopy ? newer.palette : original.palette)
            XCTAssertNil(editing.preview)
            let after = await editing.document.snapshot()
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            await session.shutdown()
        }
    }

    func testPasteFileSurvivesRefreshAndRejectsChangedContext() async throws {
        enum Change: CaseIterable { case refresh, reopen, folder, clipboard }

        for change in Change.allCases {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let folder = fixture.root.appendingPathComponent("Collection")
            let otherFolder = fixture.root.appendingPathComponent("Other collection")
            for path in [folder, otherFolder] { try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true) }
            let externalFile = fixture.root.appendingPathComponent("External room.nbt")
            let external = BlockClipboard(
                dataVersion: 3955, size: SIMD3(3, 1, 1), palette: [try BlockCatalog.resolve("stone")], indices: [0, 0, 0], objects: [])
            try StructureFormat.write(external, to: externalFile)
            let dialogs = WindowDialogs(fileSelection: { _ in externalFile }) { panel, complete in
                XCTAssertTrue(panel is NSOpenPanel)
                XCTAssertFalse(panel.isVisible)
                complete(.OK)
            }
            let session = DocumentSession(options: fixture.session.options, dialogs: dialogs)
            session.open(fixture.file, preparedMaterials: try TestResources.materials())
            await session.waitForOpening()
            let editing = try XCTUnwrap(session.editing)
            editing.retainClipboard(fixture.value)
            let before = await editing.document.snapshot()
            let workshop = session.workshop
            let collection = workshop.collection
            collection.configureSavedCopies(directory: nil)
            session.application.preferences.structureCollection = folder
            workshop.browseCollection()
            await collection.waitUntilIdle()
            XCTAssertTrue(collection.matches.isEmpty)
            XCTAssertTrue(collection.isReady)

            let entered = expectation(description: "Editing file worker held")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let hold = Task {
                try await editing.files.run {
                    entered.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [entered], timeout: 5)
            let reading = expectation(description: "Selected external file is waiting to be read")
            withObservationTracking {
                _ = editing.preparingFile
            } onChange: {
                reading.fulfill()
            }
            workshop.pasteStructureFile()
            await fulfillment(of: [reading], timeout: 5)
            XCTAssertTrue(editing.preparingFile)
            let newer = BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [try BlockCatalog.resolve("gold_block")], indices: [0], objects: [])
            switch change {
            case .refresh:
                let revision = collection.revision
                collection.refresh()
                await collection.waitUntilIdle()
                XCTAssertNotEqual(collection.revision, revision)
            case .reopen:
                workshop.collectionShown = false
                workshop.browseCollection()
                await collection.waitUntilIdle()
            case .folder:
                collection.load(otherFolder)
                await collection.waitUntilIdle()
            case .clipboard:
                editing.retainClipboard(newer)
            }
            release.signal()
            try await hold.value
            await workshop.waitUntilReady()
            if change == .refresh {
                XCTAssertFalse(workshop.collectionShown, editing.statusModel.fileMessage)
                XCTAssertTrue(editing.canPaintStructure)
                XCTAssertEqual(editing.clipboard?.palette, external.palette)
                XCTAssertEqual(editing.clipboardAnchor, BlockPosition(x: 1, y: 0, z: 0))
            } else {
                XCTAssertTrue(workshop.collectionShown)
                XCTAssertEqual(editing.clipboard?.palette, change == .clipboard ? newer.palette : fixture.value.palette)
                XCTAssertNil(editing.preview)
            }
            let after = await editing.document.snapshot()
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            await session.shutdown()
        }
    }
}
