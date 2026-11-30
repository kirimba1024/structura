import AppKit
import Document
import Editing
import Formats
import Meshing
import Rendering
import SwiftUI
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class SceneVisibilityTests: XCTestCase {
    func testHiddenEntitiesDoNotInterceptHoverOrClickAndShowingThemRestoresPicking() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        session.startSelecting()
        let ray = fixture.ray(2.1)
        session.hover(ray)
        await session.inspection.waitUntilIdle()
        XCTAssertNotNil(session.inspection.entity)
        session.pickTarget(ray, extending: false)
        await editing.waitForSelection()
        XCTAssertNotNil(editing.selectedEntity)
        session.viewOptions.showsCreatures = false
        XCTAssertNil(session.inspection.entity)
        session.hover(ray)
        await session.inspection.waitUntilIdle()
        XCTAssertNil(session.inspection.entity)
        XCTAssertEqual(session.inspection.name, "Stone")
        session.pickTarget(ray, extending: false)
        await editing.waitForSelection()
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(editing.selection?.lower, .init(x: 2, y: 0, z: 2))
        session.viewOptions.showsCreatures = true
        session.hover(ray)
        await session.inspection.waitUntilIdle()
        session.pickTarget(ray, extending: false)
        await editing.waitForSelection()
        XCTAssertNotNil(session.inspection.entity)
        XCTAssertNotNil(editing.selectedEntity)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }

    func testEntityIsolationAndDisplayedPlayerRespectTheSameVisibilitySwitch() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let cow = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(cow)
        await editing.waitForSelection()
        let revision = editing.documentRevision
        let history = editing.statusModel.history
        let host = NSHostingView(rootView: WorkshopContainer(session: session).frame(width: 1040, height: 480))
        host.frame = CGRect(x: 0, y: 0, width: 1040, height: 480)
        _ = try await waitForViewport(in: host, session: session)
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertFalse(child === session)
        XCTAssertFalse(copy.document === editing.document)
        let viewport = try await waitForViewport(in: host, session: child)
        let texture = try SceneCapture.texture(in: child)
        let copiedCow = try XCTUnwrap(copy.selectedEntity)
        let copiedPoint = try EntityTree.block(copiedCow.data)
        let copiedColumn = try await copy.document.column(copiedPoint.column)
        let storedCow = try XCTUnwrap(copiedColumn?.entities.first { $0.data == copiedCow.data })
        let copyRay = BlockRay(origin: copiedCow.position + SIMD3(0, 5, 0), direction: SIMD3(0, -1, 0))
        let center = copiedCow.position + SIMD3(0, 1, 0)
        let eye = center + SIMD3(4, 2, -6)
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(center - eye)), aspect: 1.6, inputAt: nil)
        var pixels: [[UInt8]] = []
        for visible in [true, false, true] {
            child.viewOptions.showsCreatures = visible
            child.hover(copyRay)
            await child.inspection.waitUntilIdle()
            child.pickTarget(copyRay, extending: false)
            await copy.waitForSelection()
            XCTAssertEqual(child.inspection.entity, visible ? storedCow : nil)
            XCTAssertEqual(copy.selectedEntity, visible ? storedCow : nil)
            var frame = viewport.sceneFrame(texture: texture, camera: camera)
            frame.selection = nil
            frame.bounds = nil
            frame.hover = nil
            frame.pending = nil
            frame.auras = []
            frame.guides = nil
            frame.visibleArea = nil
            frame.view.distanceFog = false
            frame.view.animatedTextures = false
            frame.time = 0
            frame.effectTime = 0
            XCTAssertEqual(frame.view.showsCreatures, visible)
            XCTAssertNotNil(frame.isolatedTerrain)
            pixels.append(try await SceneCapture.pixels(frame, in: child))
        }
        XCTAssertNotEqual(pixels[0], pixels[1])
        XCTAssertEqual(pixels[0], pixels[2])
        XCTAssertEqual(editing.selectedEntity, cow)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        _ = try await waitForViewport(in: host, session: session)
        let data: NBT = .compound(["Pos": .list(type: 6, [.double(12.5), .double(1), .double(4.5)])])
        let player = PlayerData(
            id: "visibility-player", name: "Visible Player", file: fixture.root.appendingPathComponent("player.dat"), world: fixture.root,
            nested: false, root: data, player: data, digest: Data(), dataVersion: 3955)
        session.showPlayer(player)
        await session.waitForPlayerGeometry()
        let entity = try XCTUnwrap(session.scenePlayer.entity)
        let ray = BlockRay(origin: SIMD3(12.5, 1.5, 0.5), direction: SIMD3(0, 0, 1), additionalEntities: [entity])
        for visible in [true, false, true] {
            session.viewOptions.showsCreatures = visible
            session.scenePlayer.clear()
            session.hover(ray)
            await session.inspection.waitUntilIdle()
            session.pickTarget(ray, extending: false)
            await session.scenePlayer.waitUntilIdle()
            XCTAssertEqual(session.inspection.entity == entity, visible)
            XCTAssertEqual(session.scenePlayer.selected?.id, visible ? player.id : nil)
        }
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    private func waitForViewport(in host: NSView, session: DocumentSession) async throws -> MetalViewport {
        func viewport(in view: NSView) -> MetalViewport? {
            if let viewport = view as? MetalViewport { return viewport }
            return view.subviews.lazy.compactMap { viewport(in: $0) }.first
        }
        for _ in 0..<100 {
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            if let viewport = viewport(in: host), viewport.session === session { return viewport }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The native viewport did not switch to the active document")
        return try XCTUnwrap(viewport(in: host))
    }

    func testHidingEntitiesRejectsAPickAlreadyWaitingForItsShape() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        let began = expectation(description: "Pick reached entity geometry")
        let gate = VisibilityReadGate(began: began)
        var ray = fixture.ray(2.1)
        ray.entityShape = { _ in
            await gate.wait()
            return nil
        }
        session.pickTarget(ray, extending: false)
        let pending = editing.selectionModel.picking.task
        await fulfillment(of: [began], timeout: 3)
        session.viewOptions.showsCreatures = false
        await gate.release()
        await pending?.value
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(editing.selection?.lower, point)
        await session.shutdown()
    }
}

private actor VisibilityReadGate {
    let began: XCTestExpectation
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?
    init(began: XCTestExpectation) { self.began = began }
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
