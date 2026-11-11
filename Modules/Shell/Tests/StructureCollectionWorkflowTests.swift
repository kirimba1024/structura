import AppKit
import Assets
import CryptoKit
import Diagnostics
import Document
import Editing
import Formats
import Meshing
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import Workshop
import WorldModel
import XCTest

@testable import Shell

@MainActor final class StructureCollectionWorkflowTests: XCTestCase {
    func testCollectionPublishesResourceWarningsBeforeAnyDocumentIsOpened() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let session = fixture.session
        XCTAssertNil(session.editing)
        session.workshop.browseCollection()
        let collection = session.workshop.collection
        collection.load(fixture.root)
        await collection.waitUntilIdle()
        let warning = "Collection test texture uses a fallback"
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0], resourceIssues: [warning])
        let panel = StructureCollectionPanel(session: session, materials: materials)
        await panel.prepareResources()
        let entry = try XCTUnwrap(collection.pageEntries.first)
        collection.show(entry.id)
        await collection.waitUntilIdle()
        XCTAssertNotNil(collection.previews[entry.id]?.image)
        XCTAssertTrue(session.issues.issues.contains { $0.text == "Collection textures: " + warning && $0.occurrences == 1 })
        await panel.prepareResources()
        XCTAssertTrue(session.issues.issues.contains { $0.text == "Collection textures: " + warning && $0.occurrences == 1 })
        XCTAssertNil(session.editing)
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
            try await workshop.openCollectionEntry(selected, revision: workshop.collection.revision)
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
        do {
            try await workshop.openCollectionEntry(entry, revision: ticket)
            XCTFail("A stale catalog callback opened a structure")
        } catch is CancellationError {}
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
        let importItem = try XCTUnwrap(fileMenu.item(withTitle: "Import structure…"))
        try invoke(importItem)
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
        workshop.browseCollection()
        collection.load(folder)
        await collection.waitUntilIdle()
        let materials = try TestResources.materials()
        collection.setMaterials(materials)
        for entry in collection.pageEntries { collection.show(entry.id) }
        await collection.waitUntilIdle()
        let first = try XCTUnwrap(collection.pageEntries.first)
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
