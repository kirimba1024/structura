import AppKit
import Assets
import DataUI
import Document
import Editing
import Formats
import Meshing
import Metal
import PixelUI
import QuartzCore
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class PassiveEntitySelectionTests: XCTestCase {
    func testCrowdingKeepsTheNameOverItsHeadAndRetainsTheFullDetails() throws {
        let entity = WorldEntity(
            id: "minecraft:horse", position: .zero, yaw: 0,
            data: .compound([
                "Health": .float(40), "active_effects": .list(type: 10, [.compound(["id": .string("minecraft:speed"), "duration": .int(100)])]),
            ]))
        let status = EntityStatus(entity: entity, name: "Saved horse")
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let anchor = CGPoint(x: 350, y: 300)
        let full = try XCTUnwrap(SceneTargetLabelLayout.place(anchor, status: status, animation: true, in: bounds, excluding: []))
        XCTAssertFalse(full.compact)
        let obstacle = CGRect(x: full.nameRect.maxX + 1, y: 240, width: 300, height: 80)
        let crowded = try XCTUnwrap(SceneTargetLabelLayout.place(anchor, status: status, animation: true, in: bounds, excluding: [obstacle]))
        XCTAssertTrue(crowded.compact)
        XCTAssertEqual(crowded.nameRect.midX, full.nameRect.midX)
        XCTAssertEqual(crowded.nameRect.maxY, full.nameRect.maxY)
        XCTAssertEqual(crowded.nameRect.maxY, anchor.y - 6)
        XCTAssertFalse(crowded.rect.intersects(obstacle))
        XCTAssertEqual(status.health, 40)
        XCTAssertTrue(status.detail.contains("40"))
        XCTAssertNil(SceneTargetLabelLayout.place(anchor, status: status, animation: true, in: bounds, excluding: [full.nameRect]))
    }

    func testNearPlaneAndOffscreenHeadsNeverClampNamesToAnUnrelatedScreenEdge() throws {
        let camera = CameraSnapshot(position: .zero, forward: SIMD3(0, 0, 1), aspect: 4 / 3, inputAt: nil)
        let size = CGSize(width: 800, height: 600)
        XCTAssertNil(SceneTargetLabelLayout.project(SIMD3<Double>(0, 0, 0.04), camera: camera, size: size))
        XCTAssertNil(SceneTargetLabelLayout.project(SIMD3<Double>(0, 0, -1), camera: camera, size: size))
        XCTAssertNil(SceneTargetLabelLayout.project(SIMD3<Double>(5, 0, 1), camera: camera, size: size))
        XCTAssertNil(SceneTargetLabelLayout.project(SIMD3<Double>(0, 5, 1), camera: camera, size: size))
        for distance in [0.06, 0.5, 4, 40] {
            XCTAssertEqual(SceneTargetLabelLayout.project(SIMD3<Double>(0, 0, distance), camera: camera, size: size), CGPoint(x: 400, y: 300))
        }
    }

    func testFirstRepeatedAndDelayedHorseSelectionPreserveWorldPixelsDataAndPreviewGeneration() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:horse")
        defer { fixture.remove() }
        var value = fixture.value
        value.entities = try (value.entities ?? []).enumerated().map { index, node in
            guard case .compound(var fields) = node else { throw WorldError.invalid("Expected horse") }
            fields["Pos"] = .list(type: 6, [.double(3 + Double(index) * 6), .double(1), .double(2.5)])
            fields["Rotation"] = .list(type: 5, [.float(Float(index * 65)), .float(20)])
            fields["Health"] = .float(20)
            return .compound(fields)
        }
        try StructureFormat.write(value, to: fixture.file)
        let disk = try Data(contentsOf: fixture.file)
        let materials = try TestResources.java1211Materials()
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        session.startSelecting()
        let editing = try XCTUnwrap(session.editing)
        let shapes = try XCTUnwrap(editing.entityShapes)
        let renderer = try XCTUnwrap(session.renderer)
        let device = try XCTUnwrap(session.device)
        let entities = try WorldEntity.read(.list(type: 10, value.entities ?? []))
        let coordinator = try XCTUnwrap(session.coordinator)
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        var terrain = await coordinator.statistics()
        while terrain.requested == 0 || terrain.active > 0 || terrain.processed < terrain.requested {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return XCTFail("The initial scene did not finish loading") }
            try await Task.sleep(for: .milliseconds(10))
            terrain = await coordinator.statistics()
        }
        XCTAssertEqual(terrain.failed, 0)
        XCTAssertTrue(terrain.errors.isEmpty)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 192, height: 192, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(6, 5, 14), forward: simd_normalize(SIMD3(0, -3, -12)), aspect: 1, inputAt: nil)
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 192, height: 192)
        func pixels() async -> [UInt8] {
            var frame = viewport.sceneFrame(texture: texture, camera: camera)
            XCTAssertNil(frame.preview)
            XCTAssertFalse(frame.animatedEntities)
            frame.selection = nil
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
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    await renderer.draw(frame) { _, error in
                        XCTAssertNil(error)
                        done.resume()
                    }
                }
            }
            var bytes = [UInt8](repeating: 0, count: 192 * 192 * 4)
            texture.getBytes(&bytes, bytesPerRow: 192 * 4, from: MTLRegionMake2D(0, 0, 192, 192), mipmapLevel: 0)
            return bytes
        }
        let baseline = await pixels()
        XCTAssertGreaterThan(Set(stride(from: 0, to: baseline.count, by: 4).map { Array(baseline[$0..<$0 + 3]) }).count, 8)
        func assertPixels(_ actual: [UInt8], phase: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(actual.count, baseline.count, file: file, line: line)
            let differences = zip(actual, baseline).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
            XCTAssertEqual(differences, 0, phase, file: file, line: line)
        }
        let before = await editing.document.snapshot().stateDigest
        let revision = editing.documentRevision
        let previewGeneration = editing.previewTicket
        for index in [0, 1, 0, 0, 1] {
            let entity = entities[index]
            let prepared = try await shapes.shape(entity)
            let shape = try XCTUnwrap(prepared)
            let start = shape.labelPosition() + SIMD3(0, 4, 0)
            let began = expectation(description: "Horse pick reached its prepared geometry")
            let gate = PassiveSelectionGate(began: began)
            var ray = BlockRay(origin: start, direction: SIMD3(0, -1, 0))
            ray.entityShape = { candidate in
                await gate.wait()
                return try await shapes.shape(candidate)
            }
            let old = editing.selectedEntity
            session.entityDrag.begin(ray, editing: editing, session: session)
            session.pickTarget(ray, extending: false)
            session.entityDrag.release(ray)
            await fulfillment(of: [began], timeout: 3)
            XCTAssertEqual(editing.selectedEntity, old)
            XCTAssertFalse(session.entityDrag.isActive)
            XCTAssertFalse(session.entityTransform.enabled)
            let delayed = await pixels()
            assertPixels(delayed, phase: "Delayed selection \(index)")
            await gate.release()
            await editing.waitForSelection()
            XCTAssertEqual(editing.selectedEntity, entity)
            XCTAssertTrue(editing.selectionModel.selectedShape === shape)
            XCTAssertEqual(editing.sceneEntityBox?.lower, shape.lower)
            XCTAssertEqual(editing.sceneEntityBox?.upper, shape.upper)
            XCTAssertEqual(editing.previewTicket, previewGeneration)
            XCTAssertNil(editing.preview)
            let selected = await pixels()
            assertPixels(selected, phase: "Selected horse \(index)")
            let after = await editing.document.snapshot().stateDigest
            XCTAssertEqual(after, before)
            XCTAssertEqual(editing.documentRevision, revision)
            XCTAssertFalse(editing.hasUnsavedChanges)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
        }
        let afterTerrain = await coordinator.statistics()
        XCTAssertEqual(afterTerrain.readCount, terrain.readCount)
        XCTAssertEqual(afterTerrain.products.decodes, terrain.products.decodes)
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        await session.shutdown()
    }

    func testHidingAndRestoringAnAnimatedCaptionDoesNotResetItsPoseOrClock() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:blaze")
        defer { fixture.remove() }
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        session.startSelecting()
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        await editing.waitForSelection()
        session.maps.shown = false
        session.camera.position = entity.position + SIMD3(0, 1, -7)
        session.camera.yaw = 0
        session.camera.pitch = 0
        session.sceneAnimation.prepare(in: session)
        await session.sceneAnimation.work.wait()
        let ready = try XCTUnwrap(session.sceneAnimation.ready)
        session.selectSceneEntityClip(.idle)
        session.modelPlayback.seek(0.7)
        let target = session.modelPlayback.target
        let view = SceneTargetLabels(session: session, editing: editing)
        let host = NSHostingView(rootView: AnyView(view))
        host.frame = CGRect(x: 0, y: 0, width: 1400, height: 900)
        try await waitForAnimationHints(host, count: 1)
        let before = try XCTUnwrap(view.captions(size: host.bounds.size).first?.nameRect)
        session.camera.yaw = 180
        try await waitForAnimationHints(host, count: 0)
        XCTAssertTrue(view.captions(size: host.bounds.size).isEmpty)
        XCTAssertEqual(session.modelPlayback.clip, .idle)
        XCTAssertEqual(session.modelPlayback.position, 0.7, accuracy: 0.0001)
        XCTAssertEqual(session.modelPlayback.target, target)
        XCTAssertEqual(session.sceneAnimation.ready?.key, ready.key)
        session.camera.yaw = 0
        try await waitForAnimationHints(host, count: 1)
        XCTAssertEqual(view.captions(size: host.bounds.size).first?.nameRect, before)
        XCTAssertEqual(session.modelPlayback.clip, .idle)
        XCTAssertEqual(session.modelPlayback.position, 0.7, accuracy: 0.0001)
        host.rootView = AnyView(EmptyView())
        try await waitForAnimationHints(host, count: 0)
        XCTAssertEqual(session.modelPlayback.clip, .still)
        await session.shutdown()
    }

    private func waitForAnimationHints(_ host: NSView, count: Int) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        repeat {
            host.layoutSubtreeIfNeeded()
            CATransaction.flush()
            if animationHints(host) == count { return }
            try await Task.sleep(for: .milliseconds(10))
        } while ProcessInfo.processInfo.systemUptime < deadline
        XCTFail("The caption did not publish \(count) animation controls")
    }

    private func animationHints(_ view: NSView) -> Int {
        (view as? HoverHintTarget).map { $0.accessibilityHelp()?.hasPrefix("Entity animation ·") == true ? 1 : 0 }
            ?? view.subviews.reduce(0) { $0 + animationHints($1) }
    }
}

private actor PassiveSelectionGate {
    let began: XCTestExpectation
    private var entered = false
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(began: XCTestExpectation) { self.began = began }
    func wait() async {
        guard !released else { return }
        if !entered {
            entered = true
            began.fulfill()
        }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        released = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}
