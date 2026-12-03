import AppKit
import Assets
import Document
import Editing
import Formats
import Meshing
import Observation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class StartupWorkflowTests: XCTestCase {
    func testStartupEntersIsolateAndFirstSaveKeepsUndoRedoAndReopening() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let root = fixture.session
        let original = try Data(contentsOf: fixture.file)
        XCTAssertNil(root.editing)
        let delegate = ApplicationDelegate(session: root)
        delegate.startWorkspace()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing, child.details)
        let document = editing.document
        let virtualFile = try XCTUnwrap(editing.structure?.file)
        XCTAssertTrue(root.workshop.documentForPresentation === child)
        XCTAssertNil(root.editing)
        XCTAssertTrue(child.canNavigateWorkspace)
        XCTAssertTrue(editing.isNewStructure)
        XCTAssertTrue(child.isFlying)
        XCTAssertFalse(child.paintCatalogShown)
        XCTAssertEqual(editing.brushModel.pointerTool, .select)
        XCTAssertFalse(FileManager.default.fileExists(atPath: virtualFile.path))
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        editing.perform(label: "Place stone") { document, id in try await document.fill(BlockSelection(.zero, .zero), with: stone, id: id) }
        await editing.waitForAction()
        let destination = fixture.root.appendingPathComponent("First structure.nbt")
        try await editing.saveAccepted(refreshView: false, destination: destination)
        XCTAssertTrue(child.editing === editing)
        XCTAssertTrue(editing.document === document)
        XCTAssertFalse(editing.isNewStructure)
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertTrue(child.title.contains("First structure.nbt"))
        XCTAssertEqual(try StructureFormat.read(destination).state(.zero), stone)
        EditorCommand.undo.perform(in: child)
        await editing.waitForAction()
        let undone = try await document.readSelection(BlockSelection(.zero, .zero))
        XCTAssertTrue(undone.state(.zero)?.isAir == true)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertEqual(try StructureFormat.read(destination).state(.zero), stone)
        EditorCommand.redo.perform(in: child)
        await editing.waitForAction()
        let restored = try await document.readSelection(BlockSelection(.zero, .zero))
        XCTAssertEqual(restored.state(.zero), stone)
        XCTAssertFalse(editing.hasUnsavedChanges)
        try await root.workshop.openForEditing(destination)
        let reopened = try XCTUnwrap(root.workshop.activeEditor?.editing)
        XCTAssertTrue(root.workshop.activeEditor?.isFlying == true)
        XCTAssertFalse(root.workshop.activeEditor?.paintCatalogShown == true)
        let value = try await reopened.document.readSelection(BlockSelection(.zero, .zero))
        XCTAssertEqual(value.state(.zero), stone)
        XCTAssertFalse(reopened.isNewStructure)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: virtualFile.path))
        await root.shutdown()
    }

    func testCancelledNewStructureCanBeRetried() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let root = fixture.session
        root.workshop.createEmpty()
        root.workshop.cancelIsolationCapture()
        await root.workshop.waitUntilReady()
        XCTAssertNil(root.editing)
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertNil(root.workshop.opening)
        XCTAssertFalse(root.workshop.preparingEditor)
        XCTAssertTrue(root.issues.issues.isEmpty)
        root.workshop.createEmpty()
        await root.workshop.waitUntilReady()
        XCTAssertTrue(root.workshop.activeEditor?.editing?.isNewStructure == true)
        await root.shutdown()
    }

    func testFailedNewStructureCanRecover() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let root = fixture.session
        root.chosenClient = fixture.root.appendingPathComponent("missing-client.jar")
        root.workshop.createEmpty()
        await root.workshop.waitUntilReady()
        XCTAssertNil(root.editing)
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertNil(root.workshop.opening)
        XCTAssertFalse(root.workshop.preparingEditor)
        XCTAssertTrue(root.issues.issues.contains { $0.text.hasPrefix("Unable to create structure:") })
        root.chosenClient = nil
        root.workshop.createEmpty()
        await root.workshop.waitUntilReady()
        XCTAssertTrue(root.workshop.activeEditor?.editing?.isNewStructure == true)
        await root.shutdown()
    }

    func testCatalogMigratesDimensionBookmarksWithoutInventingAdditionalWorlds() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let world = fixture.root.appendingPathComponent("World")
        try FileManager.default.createDirectory(at: world.appendingPathComponent("DIM-1"), withIntermediateDirectories: true)
        try Data().write(to: world.appendingPathComponent("level.dat"))
        let session = fixture.session
        session.preferences.recentWorlds = [world.appendingPathComponent("DIM-1").path, world.path]
        session.catalog.refreshWorlds()
        await waitForCatalog(session.catalog)
        XCTAssertEqual(session.preferences.recentWorlds, [world.path])
        XCTAssertEqual(session.catalog.worldShortcuts.first?.url.path, world.path)
        XCTAssertTrue(session.catalog.worldShortcuts.first?.available == true)
        await session.shutdown()
    }

    func testFileFindCommandsUseTypedSearchAndKeepTheDirectScanInsideItsFolder() throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let session = fixture.session
        let menus = ApplicationMenu(session: session)
        let fileMenu = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        let command = try XCTUnwrap(fileMenu.item(withTitle: "Find…"))
        fileMenu.performActionForItem(at: fileMenu.index(of: command))
        XCTAssertEqual(session.sheet, .findFiles)
        XCTAssertEqual(session.fileDiscoveryKind, .world)
        session.sheet = nil
        let folder = fixture.root.appendingPathComponent("Search samples")
        let world = folder.appendingPathComponent("A world")
        let pack = folder.appendingPathComponent("Data pack")
        let hidden = fixture.root.appendingPathComponent("Outside the search")
        let lookalikes = folder.appendingPathComponent("Directories with file names")
        let manager = FileManager.default
        try manager.createDirectory(at: world, withIntermediateDirectories: true)
        try manager.createDirectory(at: pack, withIntermediateDirectories: true)
        try manager.createDirectory(at: hidden, withIntermediateDirectories: true)
        for name in ["level.dat", "pack.mcmeta", "Tower.nbt", "Possible pack.zip"] {
            try manager.createDirectory(at: lookalikes.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data([0]).write(to: world.appendingPathComponent("level.dat"))
        try Data([0]).write(to: folder.appendingPathComponent("Tower.nbt"))
        try Data([0]).write(to: folder.appendingPathComponent("Possible pack.zip"))
        try Data([0]).write(to: folder.appendingPathComponent("Ready layout.structurajigsaw"))
        try Data([0]).write(to: pack.appendingPathComponent("pack.mcmeta"))
        try Data([0]).write(to: hidden.appendingPathComponent("Outside.nbt"))
        try manager.createSymbolicLink(at: folder.appendingPathComponent("Linked folder"), withDestinationURL: hidden)
        XCTAssertEqual(FileDiscovery.openInput(world), RecentDocument(world, kind: .world))
        XCTAssertEqual(FileDiscovery.openInput(world.appendingPathComponent("level.dat")), RecentDocument(world, kind: .world))
        XCTAssertEqual(FileDiscovery.openInput(pack), RecentDocument(pack, kind: .jigsaw))
        XCTAssertEqual(FileDiscovery.openInput(pack.appendingPathComponent("pack.mcmeta")), RecentDocument(pack, kind: .jigsaw))
        for name in ["Possible pack.zip", "Ready layout.structurajigsaw"] {
            let file = folder.appendingPathComponent(name)
            XCTAssertEqual(FileDiscovery.openInput(file), RecentDocument(file, kind: .jigsaw))
        }
        for ext in StructureFormat.extensions {
            let file = folder.appendingPathComponent("Tower." + ext)
            XCTAssertEqual(FileDiscovery.openInput(file), RecentDocument(file, kind: .structure))
        }
        XCTAssertEqual(FileDiscovery.openInput(lookalikes.appendingPathComponent("Tower.nbt")).kind, .world)
        let worlds = try FileDiscovery.scan(folder, kind: .world, check: {})
        XCTAssertEqual(worlds.matches.map { $0.url.lastPathComponent }, ["A world"])
        let structures = try FileDiscovery.scan(folder, kind: .structure, check: {})
        XCTAssertEqual(structures.matches.map { $0.url.lastPathComponent }, ["Tower.nbt"])
        let packs = try FileDiscovery.scan(folder, kind: .jigsaw, check: {})
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: packs.matches.map { ($0.url.lastPathComponent, $0.candidate) }),
            ["Data pack": true, "Possible pack.zip": true, "Ready layout.structurajigsaw": false])
        XCTAssertNil(FileDiscovery.scope(manager.homeDirectoryForCurrentUser))
        XCTAssertThrowsError(try FileDiscovery.scan(folder, kind: .structure, check: { throw CancellationError() }))
    }

    func testFileFindMatchesDisplayedNamesAndPathsBeforeTheLimitAndPrioritizesTheChosenFolder() throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let root = try XCTUnwrap(FileDiscovery.scope(fixture.root))
        let chosen = root.appendingPathComponent("Chosen")
        let world = chosen.appendingPathComponent("Bridge World")
        let marker = world.appendingPathComponent("level.dat")
        try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
        try Data([0]).write(to: marker)
        let other = try (0..<200).map { index in
            let folder = root.appendingPathComponent("Other \(index)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let level = folder.appendingPathComponent("level.dat")
            try Data([0]).write(to: level)
            return level
        }
        let paths = other + [marker]
        let displayedPath = world.standardizedFileURL.path
        let indexed = try FileDiscovery.indexedResults(paths, in: [root], kind: .world, text: "Bridge World", check: {})
        XCTAssertEqual(indexed.matches.map(\.url.path), [displayedPath])
        XCTAssertFalse(indexed.limited)
        let direct = try FileDiscovery.scan(root, kind: .world, text: "Chosen/Bridge", check: {})
        XCTAssertEqual(direct.matches.map(\.url.path), [displayedPath])
        XCTAssertFalse(direct.limited)
        XCTAssertEqual(FileDiscovery.merge([indexed.matches, direct.matches]).matches.map(\.url.path), [displayedPath])
        let defaultResults = try FileDiscovery.indexedResults(other, in: [root], kind: .world, text: "", check: {})
        XCTAssertEqual(defaultResults.matches.count, 200)
        let merged = FileDiscovery.merge([defaultResults.matches, direct.matches], preferredFolder: chosen)
        XCTAssertEqual(merged.matches.count, 200)
        XCTAssertEqual(merged.matches.first?.url.path, displayedPath)
        XCTAssertTrue(merged.limited)
    }

    func testWorldCatalogKeepsShortcutsWhenSavesCannotBeReadAndRecoversOnRefresh() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("World catalog " + UUID().uuidString)
        let saves = root.appendingPathComponent("saves")
        let original = root.appendingPathComponent("Recent")
        let another = root.appendingPathComponent("Another recent")
        let automatic = saves.appendingPathComponent("Discovered")
        defer { try? FileManager.default.removeItem(at: root) }
        for world in [original, another, automatic] {
            try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
            try Data().write(to: world.appendingPathComponent("level.dat"))
        }
        let preferences = WorkspacePreferences()
        preferences.recentWorlds = [original.path]
        let log = IssueLog(directory: nil, mode: .off)
        let catalog = DocumentCatalog(preferences: preferences, issues: log, savesDirectory: saves)
        defer { catalog.stop() }
        await waitForCatalog(catalog)
        XCTAssertEqual(catalog.worldShortcuts.map(\.id), [original.path, automatic.path])
        XCTAssertTrue(log.issues.isEmpty)

        try FileManager.default.removeItem(at: saves)
        try Data().write(to: saves)
        preferences.recentWorlds = [another.path, original.path]
        catalog.refreshWorlds()
        await waitForCatalog(catalog)
        XCTAssertEqual(catalog.worldShortcuts.map(\.id), [another.path, original.path, automatic.path])
        XCTAssertTrue(catalog.worldShortcuts.allSatisfy(\.available))
        XCTAssertEqual(preferences.recentWorlds, [another.path, original.path])
        XCTAssertThrowsError(try FileManager.default.contentsOfDirectory(at: saves, includingPropertiesForKeys: nil)) { error in
            XCTAssertEqual(log.issues.map(\.text), ["Unable to read worlds: " + error.localizedDescription])
        }

        try FileManager.default.removeItem(at: saves)
        let replacement = saves.appendingPathComponent("Discovered again")
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: true)
        try Data().write(to: replacement.appendingPathComponent("level.dat"))
        catalog.refreshWorlds()
        await waitForCatalog(catalog)
        XCTAssertEqual(catalog.worldShortcuts.map(\.id), [another.path, original.path, replacement.path])
        XCTAssertEqual(log.issues.count, 1)
    }

    private func waitForCatalog(_ catalog: DocumentCatalog) async {
        if catalog.refreshing {
            let ready = expectation(description: "World catalog completed")
            withObservationTracking {
                _ = catalog.refreshing
            } onChange: {
                ready.fulfill()
            }
            await fulfillment(of: [ready], timeout: 5)
        }
        XCTAssertFalse(catalog.refreshing)
    }

    func testWorldOpeningReplacesTheMissingShortcutOnlyAfterSuccessAndRemembersItsOwner() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let dimension = world.appendingPathComponent("DIM-1")
        try FileManager.default.createDirectory(at: dimension.appendingPathComponent("region"), withIntermediateDirectories: true)
        let missing = world.deletingLastPathComponent().appendingPathComponent("Missing-" + UUID().uuidString)
        let unrelated = world.deletingLastPathComponent().appendingPathComponent("Other-" + UUID().uuidString)
        let preferences = WorkspacePreferences()
        preferences.recentWorlds = [missing.path, unrelated.path]
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), preferences: preferences)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(missing, preparedMaterials: materials, replacingRecentWorld: missing)
        await session.waitForOpening()
        XCTAssertNil(session.editing)
        XCTAssertEqual(preferences.recentWorlds, [missing.path, unrelated.path])
        session.open(dimension, preparedMaterials: materials, replacingRecentWorld: missing)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        XCTAssertEqual(session.dimensionID, "minecraft:the_nether")
        XCTAssertEqual(preferences.recentWorlds, [world.path, unrelated.path])
        await session.shutdown()
    }

    func testWorldPaintStartsWithPlaceAndKeepsExplicitReplaceAcrossToolChangesAndUndo() async throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let page = SectionPage(y: 0, palette: [stone, .air], indices: (0..<4096).map { $0 < 256 ? UInt16(0) : UInt16(1) })
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory-paint-startup")) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let editing = EditingSession(document: document) { _ in }
        editing.brushModel.applyImmediately = true
        editing.choosePointerTool(.paint)
        editing.chooseMaterial("minecraft:dirt")
        let ray = BlockRay(origin: SIMD3(1.5, 5, 1.5), direction: SIMD3(0, -1, 0))
        editing.beginStroke(ray)
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.waitForAction()
        let region = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 1, y: 1, z: 1))
        let placed = try await document.readSelection(region)
        XCTAssertEqual(placed.state(.zero), stone)
        XCTAssertEqual(placed.state(.init(x: 0, y: 1, z: 0))?.name, "minecraft:dirt")
        editing.brushModel.placeBlocks = false
        editing.choosePointerTool(.select)
        editing.choosePointerTool(.paint)
        editing.chooseMaterial("minecraft:gold_block")
        editing.beginStroke(ray)
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.waitForAction()
        let replaced = try await document.readSelection(region)
        XCTAssertEqual(replaced.state(.zero), stone)
        XCTAssertEqual(replaced.state(.init(x: 0, y: 1, z: 0))?.name, "minecraft:gold_block")
        editing.undo()
        await editing.waitForAction()
        let undone = try await document.readSelection(region)
        XCTAssertEqual(undone.state(.init(x: 0, y: 1, z: 0))?.name, "minecraft:dirt")
        XCTAssertFalse(editing.brushModel.placeBlocks)
        await editing.finish()
    }

    func testCancelledWorldPickerKeepsTheDocumentAndRecentPaths() async throws {
        let shown = expectation(description: "World picker requested")
        let dialogs = WindowDialogs { sheet, completion in
            let panel = sheet as? NSOpenPanel
            XCTAssertEqual(panel?.title, "Locate world")
            XCTAssertTrue(panel?.canChooseDirectories == true)
            XCTAssertTrue(panel?.canChooseFiles == true)
            shown.fulfill()
            completion(.cancel)
        }
        let preferences = WorkspacePreferences()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("Missing-" + UUID().uuidString)
        preferences.recentWorlds = [missing.path]
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), preferences: preferences, dialogs: dialogs)
        session.chooseWorld(replacing: missing)
        await fulfillment(of: [shown], timeout: 5)
        XCTAssertNil(session.editing)
        XCTAssertEqual(preferences.recentWorlds, [missing.path])
        await session.shutdown()
    }
}
