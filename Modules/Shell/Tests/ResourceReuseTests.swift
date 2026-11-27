import Analysis
import Assets
import Concurrency
import Document
import Formats
import Meshing
import Rendering
import Synchronization
import TestSupport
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
            func png(_ color: [UInt8], size: Int = 16) throws -> Data {
                try ExportImages.png((0..<(size * size)).flatMap { _ in color + [255] }, width: size, height: size)
            }
            let texture = "assets/minecraft/textures/block/stone.png"
            redData = try TestResources.archive([(texture, try png([210, 60, 40]))]).data
            blueData = try TestResources.archive([(texture, try png([40, 60, 210]))]).data
            let colormap = try png([70, 150, 60], size: 256)
            try TestResources.archive([
                ("version.json", Data(#"{"id":"1.20.4"}"#.utf8)),
                (texture, try png([100, 100, 100])),
                ("assets/minecraft/textures/colormap/grass.png", colormap),
                ("assets/minecraft/textures/colormap/foliage.png", colormap),
            ]).data.write(to: client)
            try redData.write(to: red)
            try blueData.write(to: blue)
        }

        func remove() { try? FileManager.default.removeItem(at: directory) }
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
        XCTAssertEqual(second.status, "Unable to open world")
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
        let changed = await root.changeResources(client: fixture.client, packs: [fixture.red])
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
        XCTAssertEqual(fixture.redData.count, fixture.blueData.count)
        let metadata = try FileManager.default.attributesOfItem(atPath: fixture.red.path)
        let modified = try XCTUnwrap(metadata[.modificationDate] as? Date)
        let file = try FileHandle(forWritingTo: fixture.red)
        try file.write(contentsOf: fixture.blueData)
        try file.truncate(atOffset: UInt64(fixture.blueData.count))
        try file.close()
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: fixture.red.path)
        let changed = try await reuse.load(from: fixture.client, packs: [fixture.red], using: pool, progress: { loads.record($0) })
        XCTAssertEqual(loads.value, 2)
        XCTAssertEqual(try color(changed), [40, 60, 210])
        XCTAssertNotEqual(first.fingerprint, changed.fingerprint)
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
