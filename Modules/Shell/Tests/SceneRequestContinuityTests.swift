import Assets
import Document
import Editing
import Formats
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class SceneRequestContinuityTests: XCTestCase {
    func testFlyCancelsPendingFramingWithoutMovingTheCamera() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.startSelecting()
        if session.sidePanelsShown { session.toggleSidePanels() }
        editing.select(BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 3, y: 1, z: 3)))
        await editing.waitForSelection()
        session.camera.position = SIMD3(90, 30, 80)
        let camera = session.cameraPresentation
        session.frameSelection()
        let pending = try XCTUnwrap(session.framing.task)
        session.chooseFly()
        await pending.value
        XCTAssertTrue(session.isFlying)
        XCTAssertEqual(session.cameraPresentation, camera)
        XCTAssertNil(session.framingMessage)
        session.frameSelection()
        let returning = try XCTUnwrap(session.framing.task)
        session.chooseSceneLook(false)
        await returning.value
        XCTAssertFalse(session.isFlying)
        XCTAssertEqual(session.cameraPresentation, camera)
        XCTAssertNil(session.framingMessage)
        await session.shutdown()
    }

    func testQueuedPointerTurnSupersedesThePendingFraming() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        if session.sidePanelsShown { session.toggleSidePanels() }
        editing.select(BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 3, y: 1, z: 3)))
        await editing.waitForSelection()
        session.chooseFly()
        let time = ProcessInfo.processInfo.systemUptime
        var manual = session.camera
        manual.turn(dx: 24, dy: -7, time: time)
        session.frameSelection()
        let pending = try XCTUnwrap(session.framing.task)
        session.queueCameraTurn(dx: 24, dy: -7, time: time)
        await pending.value
        session.flushCameraTurn()
        XCTAssertEqual(session.cameraPresentation, CameraPresentation(manual))
        XCTAssertNil(session.framingMessage)
        session.frameSelection()
        let fresh = try XCTUnwrap(session.framing.task)
        session.queueCameraTurn(dx: 0, dy: 0, time: time)
        session.queueCameraTurn(dx: .nan, dy: 1, time: time)
        await fresh.value
        XCTAssertNotEqual(session.cameraPresentation, CameraPresentation(manual))
        await session.shutdown()
    }

    func testChangedVisibilityRejectsThePreviousFramingAndAFreshRequestStillWorks() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 32))
        defer { fixture.remove() }
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        try StructureFormat.write(
            BlockClipboard(dataVersion: 3955, size: fixture.value.size, palette: [stone], indices: Array(repeating: 0, count: 32 * 16 * 32), objects: []),
            to: fixture.file)
        await fixture.open()
        let session = fixture.session
        session.startSelecting()
        if session.sidePanelsShown { session.toggleSidePanels() }
        session.camera.position = SIMD3(8.5, 22, 8.5)
        let camera = session.cameraPresentation
        let target = SIMD3<Double>(8.5, 8.5, 8.5)
        session.maps.projection = .top
        session.maps.slice = 8
        for change in 0..<3 {
            session.clipMode = .layer
            session.maps.slice = 8
            session.maps.projection = .top
            let pending = try XCTUnwrap(session.goToObject(target))
            switch change {
            case 0: session.clipMode = .off
            case 1: session.maps.slice = 9
            default: session.maps.projection = .north
            }
            await pending.value
            XCTAssertEqual(session.cameraPresentation, camera)
            XCTAssertNil(session.framingMessage)
        }
        session.clipMode = .layer
        session.maps.slice = 8
        session.maps.projection = .top
        await session.goToObject(target)?.value
        XCTAssertNotEqual(session.cameraPresentation, camera)
        XCTAssertNil(session.framingMessage)
        await session.shutdown()
    }

    func testFlyRejectsLatePlayerDataNavigationAndAFreshRequestStillOpensThePlayer() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        await session.players.loadIfNeeded()
        session.showPlayer(scenario.player)
        await session.waitForPlayerGeometry()
        session.scenePlayer.selectDisplayed(editing: editing)
        XCTAssertEqual(session.scenePlayer.selected?.id, scenario.player.id)
        await session.players.choose(nil)
        session.startSelecting()
        session.editSelectedPlayer()
        let pending = try XCTUnwrap(session.playerData.task)
        session.chooseFly()
        await pending.value
        XCTAssertTrue(session.isFlying)
        XCTAssertNil(session.activeDataContext)
        XCTAssertEqual(session.destination, .scene)
        session.startSelecting()
        session.editSelectedPlayer()
        await session.playerData.wait()
        XCTAssertEqual(session.activeDataContext?.target, .player)
        XCTAssertEqual(session.activeDataContext?.playerID, scenario.player.id)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }
}
