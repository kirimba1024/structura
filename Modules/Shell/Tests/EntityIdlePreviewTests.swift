import Analysis
import Assets
import Concurrency
import Formats
import Meshing
import Metal
import QuartzCore
import Rendering
import Streaming
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

final class EntityIdlePreviewTests: XCTestCase {
    @MainActor func testHiddenPreviewRevealAndQueuedTargetsKeepTheLatestContentWithoutWorldEdits() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:zombie")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let projections = editing.projections
        func value(_ name: String) -> BlockClipboard {
            BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [.init(name: name, properties: [:])], indices: [0], objects: [])
        }
        projections.shown = false
        projections.showVirtual(value("minecraft:stone"))
        await projections.waitUntilIdle()
        XCTAssertTrue(projections.shown)
        XCTAssertNotNil(projections.model)
        let revision = projections.modelRevision
        for index in 1...20 {
            projections.showVirtual(value("minecraft:stone"), at: .init(x: index, y: 2, z: 3))
        }
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.requestedBounds?.lower, .init(x: 20, y: 2, z: 3))
        XCTAssertEqual(projections.modelRevision, revision)
        projections.shown = false
        projections.showVirtual(value("minecraft:dirt"), reveal: false)
        await projections.waitUntilIdle()
        XCTAssertFalse(projections.shown)
        XCTAssertNil(projections.model)
        projections.shown = true
        await projections.waitUntilIdle()
        XCTAssertNotNil(projections.model)
        XCTAssertGreaterThan(projections.modelRevision, revision)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        projections.shown = false
        projections.showEntity(entity)
        await projections.waitUntilIdle()
        XCTAssertTrue(projections.shown)
        XCTAssertNotNil(projections.model)
        for index in 1...20 {
            var pose = EntityPose(entity)
            pose.position += SIMD3(Double(index), 0, 0)
            projections.showEntity(try EntityTransform.applying(pose, to: entity))
        }
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.requestedBounds?.lower, try EntityTree.block(entity.data) + SIMD3(20, 0, 0))
        XCTAssertNotNil(projections.model)
        XCTAssertNil(projections.failure)
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        await session.shutdown()
    }

    @MainActor func testDetachedSelectionPreviewCancelsItsPendingGPUPreparation() async throws {
        try await verifyAbandonedPreparation(replacingSelection: false)
    }

    @MainActor func testChangingSelectionCancelsThePreviousGPUPreparation() async throws {
        try await verifyAbandonedPreparation(replacingSelection: true)
    }

    @MainActor private func verifyAbandonedPreparation(replacingSelection: Bool) async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let projections = editing.projections
        func value(_ name: String) -> BlockClipboard {
            BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [.init(name: name, properties: [:])], indices: [0], objects: [])
        }
        projections.showVirtual(value("minecraft:stone"))
        await projections.waitUntilIdle()
        _ = try XCTUnwrap(projections.model)
        let blocked = expectation(description: "Graphics worker held")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let holding = Task {
            try await WorkPool.graphics.run {
                blocked.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw WorldError.invalid("Graphics worker was not released") }
            }
        }
        await fulfillment(of: [blocked], timeout: 5)
        let host = NSHostingView(
            rootView: SelectionModelView(session: session, presentation: projections.presentation, transparentBackground: true).frame(width: 64, height: 64))
        host.frame = CGRect(x: 0, y: 0, width: 64, height: 64)
        let window = NSWindow(contentRect: host.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        func findCanvas(in view: NSView) -> SelectionModelCanvas? {
            (view as? SelectionModelCanvas) ?? view.subviews.lazy.compactMap { findCanvas(in: $0) }.first
        }
        let canvas = try XCTUnwrap(findCanvas(in: host))
        let device = try XCTUnwrap(session.device)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 64, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        XCTAssertFalse(window.isVisible)
        canvas.render(texture: texture, at: 100)
        let retired = try XCTUnwrap(canvas.rendering?.task)
        if replacingSelection {
            projections.showVirtual(value("minecraft:dirt"))
            await projections.waitUntilIdle()
            for _ in 0..<50 where !retired.isCancelled {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            }
        } else {
            window.contentView = nil
        }
        XCTAssertTrue(retired.isCancelled, "An abandoned preview must cancel GPU preparation")
        window.contentView = nil
        release.signal()
        try await holding.value
        await retired.value
        XCTAssertNil(canvas.rendering)
        var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
        pixels.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 64 * 4) }
        canvas.render(texture: texture, at: 101)
        let current = try XCTUnwrap(canvas.rendering?.task)
        await current.value
        await session.renderer?.finish()
        texture.getBytes(&pixels, bytesPerRow: 64 * 4, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0)
        XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 0 }, "The current model must still render after cancellation")
        XCTAssertFalse(session.issues.issues.contains { $0.text.contains("Unable to display the model") })
        XCTAssertNil(canvas.rendering)
        XCTAssertFalse(window.isVisible)
        await session.shutdown()
    }

    @MainActor func testPreviewLayersKeepTheirGeometryAcrossParentLayoutsAndTrackRealResizes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let canvases: [NSView] = [SelectionModelCanvas(session: session, presentation: editing.projections.presentation), TargetModelCanvas()]
        for canvas in canvases {
            canvas.frame = CGRect(x: 0, y: 0, width: 240, height: 180)
            canvas.layout()
            let layer = try XCTUnwrap(canvas.layer?.sublayers?.compactMap { $0 as? CAMetalLayer }.first)
            let size = layer.drawableSize
            let scale = layer.contentsScale
            for _ in 0..<30 {
                canvas.layout()
                XCTAssertEqual(layer.frame, canvas.bounds)
                XCTAssertEqual(layer.drawableSize, size)
                XCTAssertEqual(layer.contentsScale, scale)
            }
            canvas.setFrameSize(CGSize(width: 280, height: 200))
            canvas.layout()
            XCTAssertEqual(layer.frame, canvas.bounds)
            XCTAssertEqual(layer.drawableSize, CGSize(width: 280 * scale, height: 200 * scale))
        }
        await session.shutdown()
    }

    @MainActor func testReduceMotionKeepsThirtyPreviewFramesStillAndManualInputAvailable() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try entity()
        let source = try Data(contentsOf: fixture.file)
        let projections = editing.projections
        projections.showEntity(entity)
        await projections.waitUntilIdle()
        let model = try XCTUnwrap(projections.model)
        let revision = projections.modelRevision
        XCTAssertFalse(model.motions.isEmpty)
        let host = NSHostingView(rootView: SelectionModelView(session: session, presentation: projections.presentation).frame(width: 240, height: 200))
        host.frame = CGRect(x: 0, y: 0, width: 240, height: 200)
        host.layoutSubtreeIfNeeded()
        func findCanvas(in view: NSView) -> SelectionModelCanvas? {
            if let canvas = view as? SelectionModelCanvas { return canvas }
            return view.subviews.lazy.compactMap { findCanvas(in: $0) }.first
        }
        let canvas = try XCTUnwrap(findCanvas(in: host))
        let orbit = projections.orbit
        XCTAssertEqual(canvas.reduceMotion, NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        canvas.reduceMotion = true
        for index in 0..<30 {
            let time = 100 + Double(index) / 30
            XCTAssertFalse(canvas.advanceMotion(at: time))
            let motion = canvas.motion(at: time)
            XCTAssertEqual(motion.time, 0)
            XCTAssertFalse(motion.textures)
            XCTAssertFalse(motion.entities)
            XCTAssertNil(motion.hurt)
        }
        XCTAssertEqual(projections.orbit, orbit)
        XCTAssertFalse(projections.rotationPaused)
        let drag = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: .zero, mouseButton: .left))
        drag.setDoubleValueField(.mouseEventDeltaX, value: 16)
        drag.setDoubleValueField(.mouseEventDeltaY, value: 8)
        canvas.mouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: drag)))
        XCTAssertNotEqual(projections.orbit.azimuth, orbit.azimuth)
        XCTAssertNotEqual(projections.orbit.elevation, orbit.elevation)
        let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 4, wheel2: 0, wheel3: 0))
        canvas.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: scroll)))
        XCTAssertNotEqual(projections.orbit.scale, orbit.scale)
        let playback = ModelPlayback()
        playback.select(.hurt, at: 100)
        canvas.playback = playback
        XCTAssertNil(canvas.motion(at: 100.2).hurt)
        XCTAssertEqual(playback.clip, .hurt)
        canvas.playback = nil
        canvas.reduceMotion = false
        let manual = projections.orbit
        XCTAssertTrue(canvas.advanceMotion(at: 200))
        XCTAssertTrue(canvas.advanceMotion(at: 200.04))
        XCTAssertNotEqual(projections.orbit, manual)
        XCTAssertTrue(canvas.motion(at: 201).entities)
        canvas.reduceMotion = true
        let stopped = projections.orbit
        for index in 0..<30 { XCTAssertFalse(canvas.advanceMotion(at: 300 + Double(index) / 30)) }
        XCTAssertEqual(projections.orbit, stopped)
        XCTAssertEqual(projections.modelRevision, revision)
        XCTAssertEqual(entity.data["Custom"], .long(42))
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    private func entity(leftHanded: Bool = false) throws -> WorldEntity {
        let data = try SNBT.decode(
            "{id:'minecraft:zombie',UUID:[I;1,2,3,4],Pos:[0.5d,0d,0.5d],HandItems:[{id:'minecraft:diamond_sword',count:1},{}],ArmorItems:[{},{},{id:'minecraft:diamond_chestplate',count:1},{}],Custom:42L,LeftHanded:\(leftHanded ? "1b" : "0b")}"
        )
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
    }

    func testIdleMotionIsPreparedOnceForThePreviewAndLeavesWorldPacketsStatic() throws {
        let materials = try TestResources.java1211Materials()
        let entity = try entity()
        let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
        let model = try SelectionModel.build(mesh, materials: materials)
        XCTAssertEqual(MemoryLayout<EntityPartTransform>.stride, 48)
        XCTAssertGreaterThan(model.motions.count, 0)
        XCTAssertLessThanOrEqual(model.motions.count, 5)
        XCTAssertTrue(model.motions.allSatisfy(\.valid))
        XCTAssertTrue(model.opaque.contains { $0.texture.w >= 8 })
        let library = try XCTUnwrap(materials.objects)
        let arm = try XCTUnwrap(library.parts["ZOMBIE"])
        let anchor = try XCTUnwrap(ArticulatedModel.anchor(arm, name: "right_arm", data: entity.data))
        let shoulder = anchor * SIMD4<Float>(0, 0, 0, 1)
        let hand = anchor * SIMD4<Float>(0, 10, 0, 1)
        XCTAssertGreaterThan(abs(hand.z - shoulder.z), 8)
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
        let source = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let world = try ObjectMesher(library: library, materials: materials).attach(to: source, column: column)
        XCTAssertTrue(world.motions.isEmpty)
        XCTAssertTrue(world.objects.allSatisfy { $0.motionIndex == 0 })
        XCTAssertNotNil(try TerrainPacketCodec.encode(world))
        let preview = try ObjectMesher(library: library, materials: materials).attach(to: source, column: column, animate: true)
        XCTAssertFalse(preview.motions.isEmpty)
        XCTAssertNil(try TerrainPacketCodec.encode(preview))
        XCTAssertEqual(entity.data["Custom"], .long(42))
    }

    func testGPUIdleAnimationChangesPixelsWithoutReplacingTheModelAndCanPause() async throws {
        let materials = try TestResources.java1211Materials()
        let entity = try entity(leftHanded: true)
        let model = try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let ready = try await renderer.prepareModel(model)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 256, height: 256, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        func render(_ time: Double, enabled: Bool, hurt: Float? = nil) async -> [UInt8] {
            let frame = ModelFrame(
                texture: texture, eye: ModelOrbit().eye(center: model.center, radius: model.radius, aspect: 1, projectionTangent: CameraSnapshot.tangent),
                center: model.center, aspect: 1, animatedTextures: false, animatedEntities: enabled, time: time, hurtProgress: hurt)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
            }
            var result = [UInt8](repeating: 0, count: 256 * 256 * 4)
            texture.getBytes(&result, bytesPerRow: 256 * 4, from: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0)
            return result
        }
        let rest = await render(0, enabled: true)
        let moving = await render(Double.pi / 2 / 1.34, enabled: true)
        XCTAssertNotEqual(rest, moving)
        let paused = await render(4, enabled: false)
        let later = await render(10, enabled: false)
        XCTAssertEqual(paused, later)
        let hurt = await render(0, enabled: false, hurt: 0.4)
        XCTAssertNotEqual(hurt, paused)
        let recovered = await render(0, enabled: false, hurt: 1)
        XCTAssertEqual(recovered, paused)
        await renderer.finish()
    }
}
