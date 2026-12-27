import Document
import Editing
import Formats
import Meshing
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class GoToFramingTests: XCTestCase {
    func testSearchChoosesTheClearSideOfAWallAndKeepsCursorAndSelection() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 32))
        defer { fixture.remove() }
        let target = BlockPosition(x: 8, y: 3, z: 8)
        let hive = BlockState(name: "minecraft:beehive", properties: ["facing": "north", "honey_level": "0"])
        var indices = fixture.value.indices
        var palette = fixture.value.palette
        for y in 1..<12 { for x in 1..<16 { indices[x + 6 * 32 + y * 32 * 32] = 1 } }
        indices[target.x + target.z * 32 + target.y * 32 * 32] = UInt32(palette.count)
        palette.append(hive)
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: 3955, size: fixture.value.size, palette: palette, indices: indices, objects: fixture.value.objects,
                entities: fixture.value.entities), to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.camera.position = SIMD3(8.5, 3.5, 1.5)
        session.camera.yaw = 0
        session.camera.pitch = 0
        session.startLooking()
        session.camera.keys.insert(ViewportKey.w)
        let chosen = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(chosen, extending: false)
        editing.search.kind = .blocks
        editing.search.text = "beehive"
        editing.search.find(selection: nil, cells: nil, center: session.camera.position)
        await editing.search.waitUntilIdle()
        let match = try XCTUnwrap(editing.search.chosen)
        await session.goToSearchResult(match, editing: editing)
        XCTAssertTrue(session.cursorMode)
        XCTAssertTrue(session.camera.keys.isEmpty)
        XCTAssertGreaterThan(session.camera.position.z, 6.5)
        let ray = BlockRay(origin: session.camera.position, direction: target.vector + 0.5 - session.camera.position)
        let hit = try await ray.hit { try await editing.document.column($0) }
        XCTAssertEqual(hit?.position, target)
        XCTAssertEqual(editing.selection?.lower, chosen)
        XCTAssertNil(session.framingMessage)
        let contentHistory = await editing.document.history()
        XCTAssertTrue(contentHistory.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testEnclosedTargetKeepsTheCameraUntilLayerRevealsIt() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 32))
        defer { fixture.remove() }
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        try StructureFormat.write(
            BlockClipboard(dataVersion: 3955, size: fixture.value.size, palette: [stone], indices: [UInt32](repeating: 0, count: 32 * 16 * 32), objects: []),
            to: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let target = SIMD3<Double>(8.5, 8.5, 8.5)
        session.camera.position = SIMD3(8.5, 22, 8.5)
        let original = session.camera.position
        let bytes = try Data(contentsOf: fixture.file)
        await session.goToObject(target)?.value
        XCTAssertEqual(session.camera.position, original)
        XCTAssertEqual(session.framingMessage, "No clear view of this target · Try Slice in Map")
        XCTAssertTrue(session.cursorMode)
        session.maps.projection = .top
        session.maps.slice = 8
        session.clipMode = .layer
        await session.goToObject(target)?.value
        XCTAssertNotEqual(session.camera.position, original)
        XCTAssertNil(session.framingMessage)
        let contentHistory = await editing.document.history()
        XCTAssertTrue(contentHistory.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testNewCameraSelectionAndDocumentRejectThePreviousFraming() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 32))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let target = SIMD3<Double>(8.5, 3.5, 8.5)
        var pending = session.goToObject(target)
        let manual = SIMD3<Double>(24, 14, 24)
        session.moveCamera(to: manual)
        await pending?.value
        XCTAssertEqual(session.camera.position, manual)
        pending = session.goToObject(target)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await pending?.value
        XCTAssertEqual(session.camera.position, manual)
        _ = try await editing.document.fill(BlockSelection(.zero, .zero), with: BlockState(name: "minecraft:gold_block", properties: [:]), id: UUID())
        await session.goToObject(target)?.value
        XCTAssertEqual(session.camera.position, manual)
        let other = fixture.root.appendingPathComponent("other.nbt")
        try StructureFormat.write(fixture.value, to: other)
        pending = session.goToObject(target)
        session.open(other, preparedMaterials: editing.exportMaterials)
        await session.waitForOpening()
        XCTAssertFalse(session.editing === editing)
        let opened = session.camera.position
        await pending?.value
        XCTAssertEqual(session.camera.position, opened)
        await session.shutdown()
    }

    func testFrameSelectionContinuesWhileSearchChanges() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 32))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let manual = SIMD3<Double>(24, 14, 24)
        session.moveCamera(to: manual)
        editing.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        session.frameSelection()
        let frame = try XCTUnwrap(session.framing.task)
        editing.search.text = "chest"
        editing.search.kind = .blocks
        editing.search.find(selection: nil, cells: nil, center: manual)
        await frame.value
        await editing.search.waitUntilIdle()
        XCTAssertNotEqual(session.camera.position, manual)
        await session.shutdown()
    }

    func testZoomCancelsTheRunningFrameAndASecondFrameStillWorks() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(16, 8, 16))
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        try await root.workshop.openForEditing(fixture.file)
        let session = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        await editing.projections.waitUntilIdle()
        await editing.previewWork.wait()
        let pool = editing.previewPool
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let occupied = expectation(description: "Frame worker is held")
        let holding = Task {
            try await pool.run {
                occupied.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [occupied], timeout: 3)
        let queuedBeforeFrame = pool.outstanding
        session.frameSelection()
        let previous = try XCTUnwrap(session.framing.task)
        let deadline = ContinuousClock.now + .seconds(3)
        while pool.outstanding <= queuedBeforeFrame, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertGreaterThan(pool.outstanding, queuedBeforeFrame)
        XCTAssertEqual(session.framingMessage, "Finding a clear view…")
        let priorPosition = session.camera.position
        session.zoomStructure(factor: 0.8)
        let zoomed = session.cameraPresentation
        XCTAssertNotEqual(zoomed.position, priorPosition)
        XCTAssertNil(session.framingMessage)
        XCTAssertFalse(session.framing.running)
        gate.signal()
        try await holding.value
        await previous.value
        XCTAssertEqual(session.cameraPresentation, zoomed)
        XCTAssertNil(session.framingMessage)
        session.frameSelection()
        await session.waitForFraming()
        XCTAssertNotEqual(session.camera.position, zoomed.position)
        await root.shutdown()
    }

    func testOnlyTheLatestTargetCanMoveTheCameraAndMissingTerrainIsExplained() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 32))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        await verifyLatestTarget(in: session)
        let world = try missingTerrainWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        await verifyMissingTerrain(in: session, world: world)
        await session.shutdown()
    }

    private func verifyLatestTarget(in session: DocumentSession) async {
        let latest = SIMD3<Double>(24.5, 3.5, 24.5)
        let first = session.goToObject(SIMD3(8.5, 3.5, 8.5))
        let second = session.goToObject(latest)
        await first?.value
        await second?.value
        let size = session.sceneViewportSize
        let camera = CameraSnapshot(position: session.camera.position, forward: session.camera.forward, aspect: Float(size.width / size.height), inputAt: nil)
        let projected = camera.project(latest)
        XCTAssertNotNil(projected)
        XCTAssertEqual(projected?.x ?? .nan, Float(session.scenePanelWidth / size.width), accuracy: 0.001)
        XCTAssertNil(session.framingMessage)
    }

    private func missingTerrainWorld() throws -> URL {
        let world = try makeTestWorld()
        do {
            try Deflater.encode(
                NBTWriter.encode(.compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])),
                gzip: true
            ).write(to: world.appendingPathComponent("level.dat"))
            return world
        } catch {
            try? FileManager.default.removeItem(at: world)
            throw error
        }
    }

    private func verifyMissingTerrain(in session: DocumentSession, world: URL) async {
        session.open(world, preparedMaterials: session.editing?.exportMaterials)
        await session.waitForOpening()
        XCTAssertNil(session.openingFailure, session.details)
        XCTAssertNotNil(session.editing?.worldDataVersion, session.details)
        let previous = session.camera.position
        await session.goToObject(SIMD3(2000.5, 3.5, 2000.5))?.value
        XCTAssertEqual(session.camera.position, previous)
        XCTAssertEqual(session.framingMessage, "Target terrain is unavailable · Check coverage in Map")
        session.maps.projection = .top
        session.maps.slice = 3
        session.clipMode = .layer
        await session.goToObject(SIMD3(2000.5, 3.5, 2000.5))?.value
        XCTAssertEqual(session.camera.position, previous)
        XCTAssertEqual(session.framingMessage, "Target terrain is unavailable · Check coverage in Map")
    }
}
