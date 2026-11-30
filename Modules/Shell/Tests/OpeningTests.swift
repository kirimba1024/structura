import Analysis
import Assets
import Concurrency
import Document
import Formats
import MapsCore
import Meshing
import Metal
import QuartzCore
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class OpeningTests: XCTestCase {
    @MainActor func testResourceFailureKeepsThePreviousDocumentAndItsUnsavedHistory() async throws {
        let first = try makeTestWorld()
        let second = try makeTestWorld()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        for world in [first, second] { try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat")) }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        session.open(first, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let renderer = session.renderer
        let maps = session.maps
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(point, point), with: .air, id: UUID())
        session.chosenClient = second.appendingPathComponent("missing-client.jar")
        session.open(second)
        await session.waitForOpening()
        XCTAssertTrue(session.editing === editing)
        XCTAssertTrue(session.renderer === renderer)
        XCTAssertTrue(session.maps === maps)
        let status = await editing.document.status()
        XCTAssertEqual(status.revision, 1)
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        XCTAssertEqual(session.status, "Could not open " + second.lastPathComponent)
        XCTAssertEqual(session.openingFailure?.name, second.lastPathComponent)
        await session.shutdown()
    }

    @MainActor func testScenePreparationCanFailAndRetryWithTheSameAlreadyEditedData() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let setup = WorkPool(name: "Separated document setup", count: 1)
        let opened = try await DocumentContent.open(world, using: setup)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await opened.content.document.fill(BlockSelection(point, point), with: .air, id: UUID())
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let preferences = WorkspacePreferences()
        let maps = preferences.makeMapSession()
        let issues = IssueLog(directory: nil)
        let dialogs = WindowDialogs()
        for kind in 0..<3 {
            do {
                _ = try await DocumentWorkspace.open(
                    source: opened.source, content: opened.content,
                    prepareMaterials: {
                        if kind == 1 { return MaterialLibrary(textures: [], layers: [:]) }
                        if kind == 2 {
                            return MaterialLibrary(
                                textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0],
                                blockCatalog: .failure(WorldError.invalid("Injected catalog failure")))
                        }
                        throw WorldError.invalid("Injected resource failure")
                    }, device: device, openedAt: 0, setup: setup, cache: nil, maps: maps, preferences: preferences, issues: issues, dialogs: dialogs,
                    progress: { _ in }, publish: { _, _ in }, changed: {})
                XCTFail("Resource failure must reject scene preparation")
            } catch {
                XCTAssertTrue(
                    error.localizedDescription.contains(kind == 1 ? "No textures" : kind == 2 ? "Injected catalog failure" : "Injected resource failure"))
            }
        }
        let workspace = try await DocumentWorkspace.open(
            source: opened.source, content: opened.content,
            prepareMaterials: { MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0]) },
            device: device, openedAt: 0, setup: setup,
            cache: nil, maps: maps, preferences: preferences, issues: issues, dialogs: dialogs, progress: { _ in }, publish: { _, _ in }, changed: {})
        XCTAssertTrue(workspace.document === opened.content.document)
        let status = await workspace.document.status()
        XCTAssertEqual(status.revision, 1)
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        await workspace.retire().value
    }

    @MainActor func testRecentlyWrittenRegionDoesNotInventAnIssueOrBlockSaving() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        let level = world.appendingPathComponent("level.dat")
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: level)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: level.path)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = session.editing
        let issues = session.issues.issues.map(\.text)
        await session.shutdown()
        XCTAssertNotNil(editing, session.details)
        XCTAssertFalse(editing?.statusModel.isDirty ?? true)
        XCTAssertFalse(issues.contains { $0.contains("World files changed") || $0.contains("recently modified") }, issues.joined(separator: "\n"))
        XCTAssertTrue(editing?.statusModel.fileMessage.isEmpty ?? false)
        XCTAssertNil(editing?.statusModel.saveNotice)
    }

    @MainActor func testInvalidIconAndTextureMetadataDoNotPreventOpeningTheWorld() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let path = "assets/journeymap/icon/entity/minecraft/donkey.png"
        let texture = "assets/minecraft/textures/block/stone.png"
        let pixels = [UInt8](repeating: 255, count: 1024)
        let png = try ExportImages.png(pixels, width: 16, height: 16)
        let pack = world.appendingPathComponent("icons.zip")
        try TestResources.archive([(path, Data([1, 2, 3])), (texture, png), (texture + ".mcmeta", Data("[]".utf8))]).data.write(to: pack)
        let assets = try LaunchOptions([]).assetURL()
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--assets", assets.path, "--pack", pack.path]))
        session.open(world)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        XCTAssertNotNil(session.renderer)
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains(path) }, session.issues.details)
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains(texture) }, session.issues.details)
        let materials = try XCTUnwrap(session.editing?.exportMaterials)
        XCTAssertEqual(materials.layers["stone"], 0)
        XCTAssertGreaterThan(try XCTUnwrap(materials.layers["dirt"]), 0)
        let models = try XCTUnwrap(materials.objects)
        XCTAssertNil(models.icons["minecraft:donkey"])
        XCTAssertFalse(session.editing?.statusModel.isDirty ?? true)
        await session.shutdown()
    }

    @MainActor func testEditorOpensAndRetiresTheWholeDocumentWithoutAWindow() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("structura-session-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let external = ProcessInfo.processInfo.environment["STRUCTURA_AUDIT_WORLD"].map { URL(fileURLWithPath: $0) }
        let world = try external ?? makeTestWorld()
        defer { if external == nil { try? FileManager.default.removeItem(at: world) } }
        if external == nil {
            let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
            try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        }
        XCTContext.runActivity(named: "Opening source: " + world.path) { _ in }
        let assets = try LaunchOptions([]).assetURL()
        let options = try LaunchOptions(["--no-cache", "--logs", folder.path, "--assets", assets.path])
        let preferences = WorkspacePreferences()
        preferences.view.ambientOcclusion = false
        let session = DocumentSession(options: options, preferences: preferences)
        session.resourcePacks = []
        session.open(world)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        XCTAssertNotNil(session.renderer)
        XCTAssertNil(session.openingStage)
        XCTAssertFalse(session.viewOptions.ambientOcclusion)
        XCTAssertEqual(preferences.recentWorlds, [world.path])
        XCTAssertFalse(session.editing?.statusModel.isDirty ?? true)
        let oldRenderer = session.renderer
        let originalMaterials = try XCTUnwrap(session.editing?.exportMaterials)
        session.open(world)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        XCTAssertFalse(session.renderer === oldRenderer)
        let repeatedMaterials = try XCTUnwrap(session.editing?.exportMaterials)
        XCTAssertEqual(
            originalMaterials.textures.withUnsafeBufferPointer { $0.baseAddress }, repeatedMaterials.textures.withUnsafeBufferPointer { $0.baseAddress })
        XCTAssertTrue(session.preferences === preferences)
        XCTAssertEqual(preferences.recentWorlds, [world.path])
        let retainedEditing = session.editing
        let retainedRenderer = session.renderer
        let retainedMaps = session.maps
        session.open(folder.appendingPathComponent("missing-world"))
        await session.waitForOpening()
        XCTAssertTrue(session.editing === retainedEditing)
        XCTAssertTrue(session.renderer === retainedRenderer)
        XCTAssertTrue(session.maps === retainedMaps)
        XCTAssertNotNil(session.coordinator)
        XCTAssertEqual(session.status, "Could not open missing-world")
        XCTAssertEqual(session.openingFailure?.name, "missing-world")
        await session.shutdown()
    }

    @MainActor func testCancelledOpeningCannotInstallADocumentLater() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("draft").path]))
        session.open(world)
        session.cancelOpening()
        await session.waitForOpening()
        XCTAssertNil(session.editing)
        XCTAssertNil(session.renderer)
        XCTAssertNil(session.coordinator)
        XCTAssertNil(session.openingStage)
        XCTAssertEqual(session.status, "Opening cancelled")
        XCTAssertEqual(session.title, "Structura")
        await session.shutdown()
    }

    @MainActor func testShutdownStopsPendingChangesAndRetainedPanels() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("draft").path]))
        session.open(world)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let region = BlockSelection(point, point)
        editing.perform { document, id in try await document.fill(region, with: BlockState.air, id: id) }
        await session.shutdown()
        let stopped = await editing.document.status()
        XCTAssertEqual(stopped.revision, 0)
        XCTAssertFalse(stopped.isDirty)
        editing.perform { document, id in try await document.fill(region, with: BlockState.air, id: id) }
        await editing.waitForAction()
        let retained = await editing.document.status()
        XCTAssertEqual(retained.revision, 0)
        XCTAssertFalse(retained.isDirty)
    }

    func testRestoredWorldStartsAndRevisitsTerrainThroughMetal() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("structura-opening-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let external = ProcessInfo.processInfo.environment["STRUCTURA_AUDIT_WORLD"].map { URL(fileURLWithPath: $0) }
        let world = try external ?? makeTestWorld()
        defer { if external == nil { try? FileManager.default.removeItem(at: world) } }
        let position = try external.map { try AnvilReader(world: $0).location().position } ?? SIMD3<Double>(8, 30, 8)
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: CACurrentMediaTime())
        let coordinator = TerrainCoordinator(
            world: world, materials: materials, renderer: renderer, radius: 16, store: store, documentView: await document.snapshot()
        ) { _ in }
        for destination in [position, position + SIMD3(16, 0, 0), position] {
            await coordinator.update(position: destination)
            var status = await coordinator.statistics()
            for _ in 0..<2000 where status.active > 0 {
                try await Task.sleep(for: .milliseconds(5))
                status = await coordinator.statistics()
            }
            XCTAssertEqual(status.active, 0)
            XCTAssertEqual(status.loaded + status.missing, status.requested)
            XCTAssertGreaterThan(status.loaded, 0)
            XCTAssertTrue(status.errors.isEmpty, status.errors.joined(separator: "\n"))
        }
        await coordinator.finish()
        await renderer.finish()
        let status = await document.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
}
