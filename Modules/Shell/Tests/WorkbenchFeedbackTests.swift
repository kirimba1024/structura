import Assets
import Combine
import Concurrency
import Document
import Editing
import Inspection
import Maps
import MapsCore
import Meshing
import Observation
import PixelUI
import Rendering
import Streaming
import SwiftUI
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

final class WorkbenchFeedbackTests: XCTestCase {
    @MainActor func testWindowCloseOffersExplicitExitWithoutTerminating() throws {
        let delegate = ApplicationDelegate(session: DocumentSession(options: try LaunchOptions([])))
        let session = delegate.session
        var terminations = 0
        session.exit.terminate = { terminations += 1 }
        session.input.active = true
        session.camera.keys = [13]
        XCTAssertFalse(delegate.windowShouldClose(NSWindow()))
        XCTAssertEqual(terminations, 0)
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertFalse(session.exit.closed)
        XCTAssertFalse(session.closing)
        XCTAssertTrue(session.camera.keys.isEmpty)
    }

    @MainActor func testIdleFlightDoesNotPublishUnchangedPlacementOrCursorPreview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let document = WorldDocument(world: root) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        let inspection = SceneInspection()
        let notifications = Mutex(0)
        withObservationTracking {
            _ = editing.preview
            _ = editing.brushModel.strokeActive
        } onChange: {
            notifications.withLock { $0 += 1 }
        }
        withObservationTracking {
            _ = inspection.preview.image
            _ = inspection.preview.modelID
            _ = inspection.preview.running
            _ = inspection.preview.message
        } onChange: {
            notifications.withLock { $0 += 1 }
        }
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<1200 {
            editing.placement.freezePlacement()
            inspection.clear()
        }
        let changes = notifications.withLock { $0 }
        print("IDLE_FLIGHT 1200 frames: \(ProcessInfo.processInfo.systemUptime-start) s, \(changes) view notifications")
        XCTAssertEqual(changes, 0)
    }
    func testLoadingCountersAndStageTimesStopAfterCancellation() {
        let progress = LoadingProgress(name: "A", step: LoadingStep(title: "Read"), at: 10)
        progress.update(LoadingStep(title: "Textures", completed: 40, total: 100), at: 12)
        progress.update(LoadingStep(title: "Textures", completed: 75, total: 100), at: 15)
        XCTAssertEqual(progress.snapshot.step.fraction, 0.75)
        XCTAssertEqual(progress.snapshot.stageElapsed(at: 16), 4)
        XCTAssertEqual(progress.snapshot.stages.first?.seconds, 2)
        progress.finish(.cancelled, at: 17)
        progress.update(LoadingStep(title: "Late result", completed: 100, total: 100), at: 18)
        XCTAssertEqual(progress.snapshot.step.title, "Textures")
        XCTAssertEqual(progress.snapshot.elapsed(at: 100), 7)
        XCTAssertEqual(progress.snapshot.stages.count, 2)
    }

    @MainActor func testCursorModeFreezesCameraAndClearsHeldMovement() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.startLooking()
        session.input.active = true
        session.camera.keys = [13]
        let position = session.camera.position
        let yaw = session.camera.yaw
        let pitch = session.camera.pitch
        session.toggleLook()
        session.camera.keys = [13]
        session.tick(at: 10, delta: 0.05, fast: false)
        XCTAssertEqual(session.camera.position, position)
        XCTAssertTrue(session.camera.keys.isEmpty)
        session.toggleLook()
        session.tick(at: 11, delta: 0.05, fast: false)
        XCTAssertEqual(session.camera.position, position)
        XCTAssertEqual(session.camera.yaw, yaw)
        XCTAssertEqual(session.camera.pitch, pitch)
        var motion = PointerMotion()
        motion.begin(at: 10)
        XCTAssertFalse(motion.accept(9, dx: 500, dy: 300))
        XCTAssertFalse(motion.accept(10.1, dx: 500, dy: 300))
        XCTAssertTrue(motion.accept(10.2, dx: 2, dy: 1))
        motion.begin(at: 20)
        XCTAssertFalse(motion.accept(20.1, dx: 500, dy: 300))
        await session.shutdown()
    }

    @MainActor func testCleanQuitDoesNotWaitForRendering() async throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        let terminated = expectation(description: "Quit")
        session.exit.terminate = { terminated.fulfill() }
        session.exit.quit(save: false)
        XCTAssertTrue(session.exit.closed)
        XCTAssertFalse(session.exit.busy)
        await fulfillment(of: [terminated], timeout: 2)
        XCTAssertTrue(session.exit.closed)
    }

    @MainActor func testFinishAndSaveForQuitDoNotWaitForPreviewRendering() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let gate = PreviewExitGate()
        let document = WorldDocument(world: world, persistence: DocumentPersistence.world(world)) {
            try await store.documentSource($0)
        }
        let editing = EditingSession(
            document: document,
            showPreview: { _ in
                await gate.wait()
                return nil
            }
        ) { _ in
            XCTFail("Save before Quit must not rebuild terrain")
        }
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
        let finished = expectation(description: "Finish without renderer")
        let saving = Task {
            await editing.finish(drainRendering: false)
            try await editing.saveAccepted(refreshView: false)
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 2)
        await gate.release()
        try await saving.value
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
        XCTAssertEqual(editing.statusModel.saveProgress?.snapshot.outcome, .completed)
    }

    @MainActor func testToolsHaveDistinctPreviewOutlines() throws {
        let selection = BlockSelection(BlockPosition(x: 1, y: 2, z: 3), BlockPosition(x: 2, y: 3, z: 4))
        let selected = SelectionUniforms(SelectionOverlay(selection: selection, preview: false, erase: false), camera: .zero)
        let paint = SelectionUniforms(SelectionOverlay(selection: selection, preview: true, erase: false, brush: true), camera: .zero)
        let erase = SelectionUniforms(SelectionOverlay(selection: selection, preview: true, erase: true, brush: true), camera: .zero)
        XCTAssertNotEqual(selected.color, paint.color)
        XCTAssertNotEqual(paint.color, erase.color)
        XCTAssertEqual(selected.dashed, 0)
        XCTAssertEqual(paint.dashed, 1)
        XCTAssertEqual(erase.dashed, 1)
    }

    @MainActor func testQuitWaitsForTheAcceptedDocumentButNotItsChangedCallback() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let gate = PreviewExitGate()
        let accepted = expectation(description: "Accepted edit")
        let finished = expectation(description: "Finish before rendering")
        let document = WorldDocument(world: world, persistence: DocumentPersistence.world(world)) {
            try await store.documentSource($0)
        }
        let editing = EditingSession(document: document) { _ in
            accepted.fulfill()
            await gate.wait()
        }
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.perform { document, id in try await document.fill(BlockSelection(point, point), with: BlockState.air, id: id) }
        await fulfillment(of: [accepted], timeout: 2)
        Task {
            await editing.finish(drainRendering: false)
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 1)
        let state = await document.status()
        XCTAssertTrue(state.isDirty)
        await gate.release()
        await editing.waitForAction()
    }

    func testMapSkyAndUnknownCellsDoNotPaintCheckerboardOverOverview() throws {
        let address = ColumnAddress(x: 0, z: 0)
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        let bounds = BlockSelection(BlockPosition.zero, BlockPosition(x: 15, y: 15, z: 15))
        for direction in [OrthographicProjection.top, .south, .east] {
            let geometry = MapGeometry(bounds: bounds, projection: direction, mode: .surface, plane: 8)
            let map = try MapProjectionRaster.build(geometry, columns: [address: column], materials: MaterialLibrary(textures: [], layers: [:]))
            XCTAssertTrue(map.pixels.allSatisfy { $0 == 0 })
            let detailed = try MapTextureRaster.build(
                map, geometry: geometry, columns: [address: column], materials: MaterialLibrary(textures: [], layers: [:]), scale: 2)
            XCTAssertTrue(detailed.allSatisfy { $0 == 0 })
        }
    }

    func testDenseMarkersAreCulledAndGroupedBeforeDrawing() {
        let entities = (0..<4096).map { MapEntity(name: "Creature", position: BlockPosition(x: $0, y: 0, z: 0)) }
        let region = MapViewRegion(center: .zero, span: 256, projection: .top)
        let markers = MapMarkerLayout.visible(entities, region: region, size: CGSize(width: 256, height: 256), icons: false)
        XCTAssertLessThanOrEqual(markers.count, 17)
        XCTAssertTrue(markers.allSatisfy { $0.point.x >= 0 && $0.point.x <= 256 })
    }

    @MainActor func testChoiceMenuContainsOptionsDirectly() {
        let host = NSHostingView(rootView: PixelChoiceMenu(selection: .constant(CreatureMarkers.auto), values: CreatureMarkers.allCases))
        host.frame = NSRect(x: 0, y: 0, width: 120, height: 28)
        host.layoutSubtreeIfNeeded()
        func popup(_ view: NSView) -> NSPopUpButton? {
            if let button = view as? NSPopUpButton { return button }
            return view.subviews.compactMap { popup($0) }.first
        }
        let button = popup(host)
        XCTAssertEqual(button?.itemTitles, CreatureMarkers.allCases.map(\.rawValue))
        XCTAssertTrue(button?.menu?.items.allSatisfy { $0.submenu == nil } == true)
    }
}

private actor PreviewExitGate {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        released = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}
