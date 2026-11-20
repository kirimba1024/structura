import AppKit
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class EntityGroupPresentationTests: XCTestCase {
    func testFirstRepeatedAndCancelledGroupMovesKeepBoundsWithThePublishedBodyDuringUpload() async throws {
        let data = (0..<2).map { index in
            NBT.compound([
                "id": .string("minecraft:cow"), "UUID": .ints([1, 2, 3, Int32(index)]),
                "Pos": .list(type: 6, [.double(2.5 + Double(index)), .double(1), .double(2.5)]),
            ])
        }
        let fixture = try ScenarioFixture(size: SIMD3(16, 8, 8), entities: data)
        defer { fixture.remove() }
        let originalFile = try Data(contentsOf: fixture.file)
        let document = try await fixture.document()
        let probe = GroupPresentationUpload()
        let editing = EditingSession(document: document, showPreview: { try await probe.show($0) }) { _ in }
        editing.exportMaterials = try TestResources.java1211Materials()
        editing.setApplyImmediately(false)
        try await editing.selectEntities(WorldEntity.read(.list(type: 10, data)))
        let original = try XCTUnwrap(editing.selectedGroup)
        for cycle in 0..<3 {
            let began = expectation(description: "Group upload \(cycle) held")
            let gate = GroupPresentationGate(began)
            defer { gate.release() }
            probe.next = gate
            let shown = try XCTUnwrap(editing.displayedGroup)
            let outline = try XCTUnwrap(editing.overlay).outline
            let body = editing.presentedPreview?.render?.identity
            let next = try original.moved(by: SIMD3((cycle + 1) * 3, 0, 0))
            editing.moveEntityGroup(to: next.bounds.lower)
            await fulfillment(of: [began], timeout: 5)
            guard case .entityGroup(let plan) = editing.preview else { return XCTFail("The group move did not reach upload") }
            XCTAssertEqual(plan.after, next)
            XCTAssertNotEqual(plan.after, shown)
            for _ in 0..<3 {
                XCTAssertEqual(editing.displayedGroup, shown)
                XCTAssertEqual(editing.overlay?.outline.lower, outline.lower)
                XCTAssertEqual(editing.overlay?.outline.upper, outline.upper)
                XCTAssertEqual(editing.presentedPreview?.render?.identity, body)
                await Task.yield()
            }
            if cycle == 2 {
                editing.cancel()
                XCTAssertEqual(editing.displayedGroup, original)
                XCTAssertNil(editing.presentedPreview)
            }
            gate.release()
            await editing.previewWork.wait()
            if cycle == 2 {
                XCTAssertNil(editing.preview)
                XCTAssertEqual(editing.displayedGroup, original)
            } else {
                XCTAssertEqual(editing.displayedGroup, next)
                XCTAssertNotEqual(editing.presentedPreview?.render?.identity, body)
            }
        }
        let status = await document.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(try Data(contentsOf: fixture.file), originalFile)
        await editing.finish()
    }

    func testViewportFramesAndGizmoStayAtTheRenderedGroupUntilEachMoveIsPublished() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        session.choosePointerTool(.select)
        session.input.active = true
        session.input.prefersLook = false
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        try await editing.selectEntities(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])))
        let original = try XCTUnwrap(editing.selectedGroup)
        let coordinator = try XCTUnwrap(session.coordinator)
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        var terrain = await coordinator.statistics()
        while terrain.requested == 0 || terrain.active > 0 || terrain.processed < terrain.requested {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return XCTFail("Initial group terrain did not finish") }
            try await Task.sleep(for: .milliseconds(10))
            terrain = await coordinator.statistics()
        }
        XCTAssertEqual(terrain.failed, 0)
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 512, height: 384)
        viewport.layoutSubtreeIfNeeded()
        XCTAssertTrue(session.canManipulateScene)
        let camera = CameraSnapshot(position: SIMD3(6, 6, 15), forward: simd_normalize(SIMD3(0, -4, -12)), aspect: 4 / 3, inputAt: nil)
        let texture = try SceneCapture.texture(in: session, width: 192, height: 144)
        func frame() -> DrawableFrame {
            var frame = viewport.sceneFrame(texture: texture, camera: camera)
            frame.hover = nil
            frame.auras = []
            frame.guides = nil
            frame.visibleArea = nil
            frame.view.animatedTextures = false
            frame.view.savedLighting = false
            frame.view.distanceFog = false
            frame.view.clouds = false
            frame.view.weather = false
            frame.time = 0
            frame.effectTime = 0
            return frame
        }
        func save(_ pixels: [UInt8], _ name: String) throws {
            guard let output = ProcessInfo.processInfo.environment["STRUCTURA_GROUP_PRESENTATION_OUTPUT"] else { return }
            let directory = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let device = try XCTUnwrap(session.device)
            let buffer = try pixels.withUnsafeBytes { bytes in
                try XCTUnwrap(device.makeBuffer(bytes: try XCTUnwrap(bytes.baseAddress), length: bytes.count, options: .storageModeShared))
            }
            try FrameCapture(
                buffer: buffer, width: texture.width, height: texture.height, stride: texture.width * 4, path: directory.appendingPathComponent(name + ".png")
            ).save()
        }
        viewport.updateGizmo(camera: camera)
        let center = try XCTUnwrap(viewport.gizmo.projection).center
        var shownFrame = frame()
        var shownPixels = try await SceneCapture.pixels(shownFrame, in: session)
        try save(shownPixels, "group-original")
        var shownGroup = original
        for distance in [3, 6] {
            let next = try original.moved(by: SIMD3(distance, 0, 0))
            let previousCenter = try XCTUnwrap(viewport.gizmo.projection).center
            editing.replacePreview(.entityGroup(EntityGroupEdit(before: original, after: next)), accepting: nil)
            viewport.updateGizmo(camera: camera)
            let waiting = frame()
            XCTAssertEqual(editing.displayedGroup, shownGroup)
            XCTAssertEqual(waiting.selection?.outline.lower, shownFrame.selection?.outline.lower)
            XCTAssertEqual(waiting.selection?.outline.upper, shownFrame.selection?.outline.upper)
            XCTAssertEqual(viewport.gizmo.projection?.center, previousCenter)
            let waitingPixels = try await SceneCapture.pixels(waiting, in: session)
            try save(waitingPixels, "group-pending-\(distance)")
            XCTAssertEqual(differences(waitingPixels, shownPixels), 0)
            await editing.previewWork.wait()
            viewport.updateGizmo(camera: camera)
            let ready = frame()
            XCTAssertNotNil(ready.preview?.geometry)
            XCTAssertEqual(editing.displayedGroup, next)
            XCTAssertEqual(viewport.gizmo.projection?.center, center + SIMD3<Double>(Double(distance), 0, 0))
            let readyPixels = try await SceneCapture.pixels(ready, in: session)
            try save(readyPixels, "group-ready-\(distance)")
            XCTAssertGreaterThan(differences(readyPixels, waitingPixels), 10)
            print(
                "GROUP_PRESENTATION distance=\(distance) waiting_changed=\(differences(waitingPixels, shownPixels)) ready_changed=\(differences(readyPixels, waitingPixels))"
            )
            shownFrame = ready
            shownPixels = readyPixels
            shownGroup = next
        }
        editing.apply()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.selectedGroup, shownGroup)
        XCTAssertEqual(editing.overlay?.outline.lower, shownFrame.selection?.outline.lower)
        XCTAssertEqual(editing.overlay?.outline.upper, shownFrame.selection?.outline.upper)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        viewport.updateGizmo(camera: camera)
        XCTAssertEqual(editing.displayedGroup, original)
        XCTAssertEqual(viewport.gizmo.projection?.center, center)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.displayedGroup, shownGroup)
        XCTAssertNil(viewport.window)
        await session.shutdown()
    }

    private func differences(_ first: [UInt8], _ second: [UInt8]) -> Int {
        stride(from: 0, to: first.count, by: 4).filter { offset in
            (0..<3).contains { abs(Int(first[offset + $0]) - Int(second[offset + $0])) > 8 }
        }.count
    }
}

@MainActor private final class GroupPresentationUpload {
    var next: GroupPresentationGate?
    func show(_ geometry: PreviewGeometry?) async throws -> PreparedPreview? {
        guard let geometry else { return nil }
        let gate = next
        next = nil
        await gate?.wait()
        try Task.checkCancellation()
        return PreparedPreview(origin: geometry.origin)
    }
}

@MainActor private final class GroupPresentationGate {
    private let began: XCTestExpectation
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    init(_ began: XCTestExpectation) { self.began = began }
    func wait() async {
        guard !released else { return }
        began.fulfill()
        await withCheckedContinuation { continuation = $0 }
    }
    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}
