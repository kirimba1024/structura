import Analysis
import AppKit
import Assets
import Atlas
import Concurrency
import Document
import Editing
import Formats
import Maps
import MapsCore
import Meshing
import Observation
import Rendering
import SwiftUI
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ResourceReuseTests: XCTestCase {
    private final class Loads: Sendable {
        private let count = Mutex(0)
        var value: Int { count.withLock { $0 } }
        func record(_ step: LoadingStep) { if step.title == "Reading resource packs" { count.withLock { $0 += 1 } } }
    }

    private struct Fixture: Sendable {
        let directory: URL
        let client: URL
        let red: URL
        let blue: URL
        let redData: Data
        let blueData: Data

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-resource-reuse-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            client = directory.appendingPathComponent("client.jar")
            red = directory.appendingPathComponent("red.zip")
            blue = directory.appendingPathComponent("blue.zip")
            let texture = "assets/minecraft/textures/block/stone.png"
            redData = try TestResources.archive([(texture, try Self.png([210, 60, 40]))]).data
            blueData = try TestResources.archive([(texture, try Self.png([40, 60, 210]))]).data
            try Self.writeClient(to: client, color: [100, 100, 100])
            try redData.write(to: red)
            try blueData.write(to: blue)
        }

        func remove() { try? FileManager.default.removeItem(at: directory) }

        static func writeClient(to url: URL, color: [UInt8]) throws {
            let colormap = try png([70, 150, 60], size: 256)
            try TestResources.archive([
                ("version.json", Data(#"{"id":"1.20.4"}"#.utf8)),
                ("assets/minecraft/textures/block/stone.png", try png(color)),
                ("assets/minecraft/textures/colormap/grass.png", colormap),
                ("assets/minecraft/textures/colormap/foliage.png", colormap),
            ]).data.write(to: url)
        }

        private static func png(_ color: [UInt8], size: Int = 16) throws -> Data {
            try ExportImages.png((0..<(size * size)).flatMap { _ in color + [255] }, width: size, height: size)
        }

        func replacePackKeepingModificationTime() throws {
            XCTAssertEqual(redData.count, blueData.count)
            let metadata = try FileManager.default.attributesOfItem(atPath: red.path)
            let modified = try XCTUnwrap(metadata[.modificationDate] as? Date)
            let file = try FileHandle(forWritingTo: red)
            try file.write(contentsOf: blueData)
            try file.truncate(atOffset: UInt64(blueData.count))
            try file.close()
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: red.path)
        }
    }

    private func color(_ materials: MaterialLibrary) throws -> [UInt8] {
        let layer = try XCTUnwrap(materials.layers["stone"])
        return Array(materials.textures[Int(layer)].rgba.prefix(3))
    }

    func testDocumentsShareResourcesButKeepEditsAndFailedOpeningSeparate() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let options = try LaunchOptions(["--no-cache", "--assets", fixture.client.path])
        let first = DocumentSession(options: options)
        let second = DocumentSession(options: options, application: first.application)
        first.isolatedDocument = second
        first.open(world)
        await first.waitForOpening()
        second.open(world)
        await second.waitForOpening()
        let original = try XCTUnwrap(first.editing, first.details)
        let other = try XCTUnwrap(second.editing, second.details)
        let materials = try XCTUnwrap(original.exportMaterials)
        let shared = try XCTUnwrap(other.exportMaterials)
        XCTAssertEqual(materials.textures.withUnsafeBufferPointer { $0.baseAddress }, shared.textures.withUnsafeBufferPointer { $0.baseAddress })
        XCTAssertTrue(try XCTUnwrap(first.renderer).materialResources === XCTUnwrap(second.renderer).materialResources)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await original.document.fill(BlockSelection(point, point), with: .air, id: UUID())
        let unchanged = try await other.document.column(point.column)
        XCTAssertEqual(unchanged?.sections[point.section]?.state(1, 1, 1).name, "minecraft:stone")
        let status = await other.document.status()
        XCTAssertFalse(status.isDirty)
        let renderer = second.renderer
        second.resourcePacks = [fixture.red]
        try FileManager.default.removeItem(at: fixture.red)
        second.open(world)
        await second.waitForOpening()
        XCTAssertTrue(second.editing === other)
        XCTAssertTrue(second.renderer === renderer)
        XCTAssertNotNil(second.openingFailure)
        XCTAssertTrue(first.editing === original)
        try fixture.blueData.write(to: fixture.red)
        second.open(world)
        await second.waitForOpening()
        let replacement = try XCTUnwrap(second.editing, second.details)
        XCTAssertEqual(try color(XCTUnwrap(replacement.exportMaterials)), [40, 60, 210])
        XCTAssertFalse(try XCTUnwrap(first.renderer).materialResources === XCTUnwrap(second.renderer).materialResources)
        XCTAssertEqual(try color(materials), [100, 100, 100])
        XCTAssertTrue(first.editing === original)
        await second.shutdown()
        await first.shutdown()
    }

    func testChangingResourcesKeepsBothDocumentsTheirHistoryInputsPreviewAndNavigation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let world = try SaveWorldFixture()
        defer { world.remove() }
        let structure = try EditorFeedbackFixture()
        defer { structure.remove() }
        try world.prepareForOpening()
        let setup = WorkPool(name: "Resource update", count: 1)
        let first = DocumentSession(options: try LaunchOptions(["--no-cache", "--assets", fixture.client.path]), setup: setup)
        first.open(world.world)
        await first.waitForOpening()
        try await first.workshop.openForEditing(structure.file)
        let second = try XCTUnwrap(first.workshop.activeEditor)
        let editing = try XCTUnwrap(first.editing, first.details)
        let isolatedEditing = try XCTUnwrap(second.editing, second.details)
        let other = try XCTUnwrap(second.editing, second.details)
        let originalRenderer = first.renderer
        let point = SaveWorldFixture.point
        XCTAssertTrue(editing.submit(.edit(RegionEdit(selection: BlockSelection(point, point), state: .air)), immediately: true))
        await editing.waitForAction()
        let history = editing.statusModel.history
        editing.select(.init(.init(x: 3, y: 1, z: 1), .init(x: 4, y: 1, z: 1)))
        first.copySelection()
        await editing.waitForAction()
        let clipboard = try XCTUnwrap(first.application.clipboard)
        editing.pasteOptions.includeAir = false
        let options = editing.pasteOptions
        let chest = BlockPosition(x: 2, y: 1, z: 2)
        editing.choose(chest, extending: false)
        editing.inspectBlock()
        await editing.waitForAction()
        editing.objectModel.objectNBT = try SNBT.encode(
            try NBTPath("test:container.long").replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .long(123)))
        let draft = try XCTUnwrap(editing.objectModel.dataInput.capture(.block(chest)))
        editing.setApplyImmediately(false)
        editing.proposeNBT(immediately: false)
        await editing.waitForAction()
        await editing.previewWork.wait()
        let previewID = editing.previewHistoryID
        first.camera.position = SIMD3(7.25, 12.5, 3.75)
        let camera = first.camera.position
        first.maps.mode = .slice
        first.maps.projection = .north
        first.maps.slice = 7
        first.maps.creatures = .dots
        let before = await editing.document.snapshot()
        let changed = await first.changeResources(client: first.chosenClient, packs: [fixture.red])
        XCTAssertTrue(changed)
        await editing.previewWork.wait()
        XCTAssertTrue(first.editing === editing)
        XCTAssertTrue(second.editing === other)
        XCTAssertFalse(first.renderer === originalRenderer)
        XCTAssertEqual(try color(XCTUnwrap(editing.exportMaterials)), [210, 60, 40])
        XCTAssertTrue(try XCTUnwrap(first.renderer).materialResources === XCTUnwrap(second.renderer).materialResources)
        XCTAssertEqual(editing.statusModel.history.entries, history.entries)
        XCTAssertEqual(editing.statusModel.history.cursor, history.cursor)
        XCTAssertTrue(editing.objectModel.dataInput.matches(draft))
        XCTAssertEqual(editing.previewHistoryID, previewID)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        XCTAssertEqual(first.application.clipboard?.id, clipboard.id)
        XCTAssertEqual(editing.pasteOptions, options)
        XCTAssertEqual(first.camera.position, camera)
        XCTAssertEqual(first.maps.mode, .slice)
        XCTAssertEqual(first.maps.projection, .north)
        XCTAssertEqual(first.maps.slice, 7)
        XCTAssertEqual(first.maps.creatures, .dots)
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        let renderer = first.renderer
        let otherRenderer = second.renderer
        let coordinator = first.coordinator
        let otherCoordinator = second.coordinator
        let selection = editing.selectionModel.snapshot
        let otherSelection = isolatedEditing.selectionModel.snapshot
        let previewGeneration = editing.previewGeneration
        let broken = fixture.directory.appendingPathComponent("broken.zip")
        try Data([1, 2, 3]).write(to: broken)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let occupied = expectation(description: "Resource reader is held")
        let holding = Task {
            try await setup.run {
                occupied.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [occupied], timeout: 3)
        let updating = expectation(description: "Resources starts checking files")
        withObservationTracking {
            _ = first.application.resourcesChanging
        } onChange: {
            updating.fulfill()
        }
        let attempt = Task { await first.changeResources(client: first.chosenClient, packs: [broken]) }
        await fulfillment(of: [updating], timeout: 3)
        let checking = SceneLoadingState(session: second)
        XCTAssertTrue(checking.active)
        XCTAssertEqual(checking.title, "Checking resource files")
        XCTAssertTrue(checking.messages.isEmpty)
        gate.signal()
        try await holding.value
        let failed = await attempt.value
        XCTAssertFalse(failed)
        let failure = SceneLoadingState(session: second)
        XCTAssertTrue(failure.failed)
        XCTAssertEqual(failure.title, "Resource update failed")
        XCTAssertFalse(failure.messages.isEmpty)
        XCTAssertTrue(first.renderer === renderer)
        XCTAssertEqual(first.resourcePacks, [fixture.red])
        XCTAssertTrue(editing.objectModel.dataInput.matches(draft))
        let reused = await first.changeResources(client: first.chosenClient, packs: [fixture.red])
        XCTAssertTrue(reused)
        XCTAssertEqual(SceneLoadingState(session: second).title, "Resources ready")
        XCTAssertTrue(SceneLoadingState(session: second).messages.isEmpty)
        XCTAssertTrue(first.renderer === renderer)
        XCTAssertTrue(second.renderer === otherRenderer)
        XCTAssertTrue(first.coordinator === coordinator)
        XCTAssertTrue(second.coordinator === otherCoordinator)
        XCTAssertEqual(editing.selectionModel.snapshot.selected, selection.selected)
        XCTAssertEqual(isolatedEditing.selectionModel.snapshot.selected, otherSelection.selected)
        XCTAssertEqual(editing.previewGeneration, previewGeneration)
        XCTAssertEqual(editing.previewHistoryID, previewID)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)

        try fixture.replacePackKeepingModificationTime()
        let refreshed = await first.changeResources(client: first.chosenClient, packs: [fixture.red])
        XCTAssertTrue(refreshed)
        XCTAssertFalse(first.renderer === renderer)
        XCTAssertFalse(second.renderer === otherRenderer)
        XCTAssertEqual(try color(XCTUnwrap(first.sceneMaterials)), [40, 60, 210])
        XCTAssertEqual(try color(XCTUnwrap(second.sceneMaterials)), [40, 60, 210])
        await editing.previewWork.wait()
        editing.cancel()
        editing.undo()
        await editing.waitForAction()
        let column = try await editing.document.column(point.column)
        XCTAssertEqual(column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15).name, "minecraft:stone")
        await second.shutdown()
        await first.shutdown()
    }

    func testOpenAtlasUsesAcceptedPacksAndRefreshReusesUnchangedSurface() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let source = try WorldAtlasSource.read(world: world)
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let executable = try XCTUnwrap(Bundle(url: products.appendingPathComponent("Structura.app"))?.executableURL)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--diagnostics", "off", "--assets", fixture.client.path]))
        defer { session.atlas.cancel() }
        session.resourcePacks = [fixture.red]
        session.open(world)
        await session.waitForOpening()
        session.openAtlas(cache: fixture.directory.appendingPathComponent("atlas-cache"), executable: executable)
        await session.atlas.wait()
        XCTAssertTrue(session.atlasShown)
        let red = try XCTUnwrap(session.atlas.manifest, session.atlas.status)
        session.atlas.zoom(0.125)
        session.atlas.pan(SIMD2(3, -2))
        let view = session.atlas.viewport
        let host = NSHostingView(rootView: MapWorkspace(session: session, usesMetal: false).preferredColorScheme(.light))
        host.frame = CGRect(x: 0, y: 0, width: 480, height: 360)
        host.appearance = NSAppearance(named: .aqua)
        func waitForColor(red: Bool) async {
            await waitForLayout(
                host,
                until: { bitmap in
                    guard let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB) else { return false }
                    let difference = color.redComponent - color.blueComponent
                    return red ? difference > 0.1 : difference < -0.1
                })
        }
        await waitForColor(red: true)

        let accepted = await session.changeResources(client: session.chosenClient, packs: [fixture.red, fixture.blue])
        XCTAssertTrue(accepted)
        await session.atlas.wait()
        let blue = try XCTUnwrap(session.atlas.manifest, session.atlas.status)
        XCTAssertNotEqual(blue.sourceKey, red.sourceKey)
        XCTAssertEqual(session.atlas.cacheState, .appearanceChanged)
        XCTAssertEqual(session.atlas.viewport, view)
        XCTAssertTrue(session.atlasShown)
        await waitForColor(red: false)

        let invalid = fixture.directory.appendingPathComponent("invalid.zip")
        try Data([1, 2, 3]).write(to: invalid)
        let rejected = await session.changeResources(client: session.chosenClient, packs: [invalid])
        XCTAssertFalse(rejected)
        XCTAssertEqual(session.resourcePacks, [fixture.red, fixture.blue])
        XCTAssertEqual(session.atlas.manifest?.created, blue.created)
        XCTAssertEqual(session.atlas.viewport, view)
        await waitForColor(red: false)

        try fixture.replacePackKeepingModificationTime()
        let unchanged = await session.changeResources(client: session.chosenClient, packs: [fixture.red])
        XCTAssertTrue(unchanged)
        XCTAssertEqual(session.atlas.manifest?.created, blue.created)
        XCTAssertFalse(session.atlas.running)
        try FileManager.default.removeItem(at: fixture.blue)
        session.atlas.refresh()
        await session.atlas.wait()
        XCTAssertEqual(session.atlas.manifest?.sourceKey, blue.sourceKey, session.atlas.status)
        XCTAssertEqual(session.atlas.cacheState, .compatible)
        XCTAssertEqual(session.atlas.statistics?.decodedColumns, 0)
        XCTAssertGreaterThan(session.atlas.statistics?.reusedTiles ?? 0, 0)
        XCTAssertEqual(session.atlas.viewport, view)
        await waitForColor(red: false)

        session.toggleMap()
        XCTAssertTrue(session.showsScene)
        try fixture.redData.write(to: fixture.red, options: .atomic)
        let replaced = await session.changeResources(client: session.chosenClient, packs: [fixture.red])
        XCTAssertTrue(replaced)
        XCTAssertFalse(session.atlas.running)
        session.toggleMap()
        XCTAssertTrue(session.atlasShown)
        await session.atlas.wait()
        XCTAssertEqual(session.atlas.manifest?.sourceKey, red.sourceKey, session.atlas.status)
        XCTAssertEqual(session.atlas.viewport, view)
        await waitForColor(red: true)
        XCTAssertEqual(try WorldAtlasSource.read(world: world), source)
        await session.shutdown()
        await WorldAtlasProcess.waitUntilIdle()
    }

    func testChangingResourcesKeepsTheReadOnlyJigsawSceneWithoutCreatingAnEditor() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let world = try SaveWorldFixture()
        defer { world.remove() }
        try world.prepareForOpening()
        let root = DocumentSession(options: try LaunchOptions(["--no-cache", "--assets", fixture.client.path]))
        root.open(world.world)
        await root.waitForOpening()
        root.openJigsawExample()
        await root.application.jigsawCommandTask?.value
        let scene = try XCTUnwrap(root.workshop.activeEditor, root.application.jigsaw.error)
        XCTAssertNil(scene.editing)
        let renderer = try XCTUnwrap(scene.renderer)
        let camera = scene.cameraPresentation
        let bounds = scene.sceneBounds
        let project = root.application.jigsaw.project
        let changed = await root.changeResources(client: root.chosenClient, packs: [fixture.red])
        XCTAssertTrue(changed)
        XCTAssertTrue(root.workshop.activeEditor === scene)
        XCTAssertNil(scene.editing)
        XCTAssertNil(scene.historyContext)
        XCTAssertFalse(scene.renderer === renderer)
        XCTAssertEqual(try color(XCTUnwrap(scene.sceneMaterials)), [210, 60, 40])
        XCTAssertEqual(scene.cameraPresentation, camera)
        XCTAssertEqual(scene.sceneBounds, bounds)
        XCTAssertEqual(root.application.jigsaw.project, project)
        let texture = try SceneCapture.texture(in: scene)
        let view = CameraSnapshot(position: scene.camera.position, forward: scene.camera.forward, aspect: 1.6, inputAt: nil)
        XCTAssertNotNil(MetalViewport(session: scene).presentationFrame(texture: texture, camera: view))
        await root.shutdown()
    }

    func testRepeatedResourcesShareStorageAndChangingPackOrderRebuilds() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let reuse = ResourceMaterials()
        let pool = WorkPool(name: "Resource reuse", count: 1)
        let loads = Loads()
        let first = try await reuse.load(from: fixture.client, packs: [fixture.red, fixture.blue], using: pool, progress: { loads.record($0) })
        let repeated = try await reuse.load(from: fixture.client, packs: [fixture.red, fixture.blue], using: pool, progress: { loads.record($0) })
        XCTAssertEqual(loads.value, 1)
        XCTAssertEqual(try color(first), [40, 60, 210])
        XCTAssertEqual(first.fingerprint, repeated.fingerprint)
        XCTAssertEqual(first.textures.withUnsafeBufferPointer { $0.baseAddress }, repeated.textures.withUnsafeBufferPointer { $0.baseAddress })
        let reordered = try await reuse.load(from: fixture.client, packs: [fixture.blue, fixture.red], using: pool, progress: { loads.record($0) })
        XCTAssertEqual(loads.value, 2)
        XCTAssertEqual(try color(reordered), [210, 60, 40])
        XCTAssertNotEqual(first.fingerprint, reordered.fingerprint)
    }

    func testInPlacePackChangesRebuildEvenWhenModificationTimeIsRestored() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let reuse = ResourceMaterials()
        let pool = WorkPool(name: "Resource changes", count: 1)
        let loads = Loads()
        let first = try await reuse.load(from: fixture.client, packs: [fixture.red], using: pool, progress: { loads.record($0) })
        try fixture.replacePackKeepingModificationTime()
        let changed = try await reuse.load(from: fixture.client, packs: [fixture.red], using: pool, progress: { loads.record($0) })
        XCTAssertEqual(loads.value, 2)
        XCTAssertEqual(try color(changed), [40, 60, 210])
        XCTAssertNotEqual(first.fingerprint, changed.fingerprint)
    }

    func testLaunchClientOverrideDisablesBothClientCommandsWithoutChangingThePreference() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let nextClient = fixture.directory.appendingPathComponent("next.jar")
        try Fixture.writeClient(to: nextClient, color: [40, 60, 210])
        let preferences = WorkspacePreferences()
        preferences.client = fixture.client
        var panels = 0
        let dialogs = WindowDialogs(fileSelection: { _ in nextClient }) { _, reply in
            panels += 1
            reply(.OK)
        }
        let overridden = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--assets", fixture.client.path]), preferences: preferences, dialogs: dialogs)
        let menu = ApplicationMenu(session: overridden)
        let resources = try XCTUnwrap(menu.root.item(withTitle: "Resources")?.submenu)
        for title in ["Choose Minecraft client…", "Use installed Minecraft"] {
            let action = try XCTUnwrap(resources.item(withTitle: title) as? CommandMenuItem)
            XCTAssertFalse(action.validateMenuItem(action))
            XCTAssertTrue(action.toolTip?.contains("--assets") == true)
        }
        overridden.chooseClient()
        overridden.useInstalledClient()
        let changed = await overridden.changeResources(client: nextClient, packs: [])
        XCTAssertFalse(changed)
        XCTAssertEqual(overridden.client?.path, fixture.client.path)
        XCTAssertEqual(preferences.client?.path, fixture.client.path)
        XCTAssertEqual(panels, 0)
        await overridden.shutdown()

        let normal = DocumentSession(options: try LaunchOptions(["--no-cache"]), preferences: preferences, dialogs: dialogs)
        let accepted = expectation(description: "The chosen client becomes active")
        withObservationTracking {
            _ = normal.chosenClient
        } onChange: {
            accepted.fulfill()
        }
        normal.chooseClient()
        await fulfillment(of: [accepted], timeout: 5)
        XCTAssertEqual(panels, 1)
        XCTAssertEqual(normal.client?.path, nextClient.path)
        XCTAssertEqual(preferences.client?.path, nextClient.path)
        await normal.shutdown()
    }

    func testAtomicClientReplacementAndSingleEntryRetention() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let reuse = ResourceMaterials()
        let pool = WorkPool(name: "Resource identity", count: 1)
        let loads = Loads()
        let first = try await reuse.load(from: fixture.client, packs: [], using: pool, progress: { loads.record($0) })
        let original = try Data(contentsOf: fixture.client)
        try original.write(to: fixture.client, options: .atomic)
        let replaced = try await reuse.load(from: fixture.client, packs: [], using: pool, progress: { loads.record($0) })
        XCTAssertEqual(loads.value, 2)
        XCTAssertEqual(first.fingerprint, replaced.fingerprint)
        _ = try await reuse.load(from: fixture.client, packs: [fixture.red], using: pool, progress: { loads.record($0) })
        _ = try await reuse.load(from: fixture.client, packs: [], using: pool, progress: { loads.record($0) })
        XCTAssertEqual(loads.value, 4)
    }

    func testRemovedResourcesFailInsteadOfReturningPreviousMaterials() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let reuse = ResourceMaterials()
        let pool = WorkPool(name: "Resource removal", count: 1)
        _ = try await reuse.load(from: fixture.client, packs: [fixture.red], using: pool)
        try FileManager.default.removeItem(at: fixture.red)
        do {
            _ = try await reuse.load(from: fixture.client, packs: [fixture.red], using: pool)
            XCTFail("Missing resource pack was reused")
        } catch {}
        try fixture.blueData.write(to: fixture.red)
        let restored = try await reuse.load(from: fixture.client, packs: [fixture.red], using: pool)
        XCTAssertEqual(try color(restored), [40, 60, 210])
    }

    func testResourcesChangingDuringPreparationAreRejectedAndRetryUsesNewContent() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let reuse = ResourceMaterials()
        let pool = WorkPool(name: "Resource stability", count: 1)
        do {
            _ = try await reuse.load(from: fixture.client, packs: [fixture.red], using: pool) { step in
                if step.title == "Finalizing resources" { try fixture.blueData.write(to: fixture.red, options: .atomic) }
            }
            XCTFail("Changed resources were accepted")
        } catch let error as WorldError { XCTAssertTrue(error.localizedDescription.contains("changed while loading")) }
        let retried = try await reuse.load(from: fixture.client, packs: [fixture.red], using: pool)
        XCTAssertEqual(try color(retried), [40, 60, 210])
    }

    func testCancelledPreparationCannotPopulateReuseAndACancelledHitCannotSucceed() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let reuse = ResourceMaterials()
        let pool = WorkPool(name: "Resource cancellation", count: 1)
        let loads = Loads()
        let started = expectation(description: "Resource preparation started")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let task = Task {
            try await reuse.load(from: fixture.client, packs: [], using: pool) { step in
                loads.record(step)
                if step.title == "Reading resource packs" {
                    started.fulfill()
                    gate.wait()
                }
            }
        }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        gate.signal()
        do {
            _ = try await task.value
            XCTFail("Cancelled preparation completed")
        } catch is CancellationError {}
        _ = try await reuse.load(from: fixture.client, packs: [], using: pool, progress: { loads.record($0) })
        XCTAssertEqual(loads.value, 2)
        let cancelled = Task { try await reuse.load(from: fixture.client, packs: [], using: pool) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            XCTFail("Cancelled reuse completed")
        } catch is CancellationError {}
    }
}
