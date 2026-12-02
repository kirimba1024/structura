import Analysis
import Assets
import Concurrency
import Document
import Formats
import Meshing
import Metal
import QuartzCore
import RenderStyle
import Rendering
import Streaming
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

final class SelectionModelPreviewTests: XCTestCase {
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

    @MainActor func testCursorPortraitPausesWhilePreparingAndReusesTheReadyModel() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let preview = session.inspection.preview
        let block = BlockPosition(x: 2, y: 0, z: 2)
        preview.update(
            SelectionRequest(selection: BlockSelection(block, block)), revision: editing.documentRevision, document: editing.document,
            materials: try XCTUnwrap(editing.exportMaterials))
        await preview.waitUntilIdle()
        XCTAssertNotNil(preview.model)
        let canvas = TargetModelCanvas()
        canvas.update(session: session, preview: preview, reduceMotion: true)
        XCTAssertEqual(canvas.frameActivity, .paused)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 80, height: 80), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer {
            window.contentView = nil
            window.close()
        }
        let uploading = try XCTUnwrap(canvas.preparation)
        for _ in 0..<60 { canvas.update(session: session, preview: preview, reduceMotion: true) }
        XCTAssertEqual(canvas.frameActivity, .paused)
        XCTAssertFalse(uploading.isCancelled)
        await uploading.value
        let ready = try XCTUnwrap(canvas.ready)
        XCTAssertEqual(canvas.frameActivity, .onDemand)
        for _ in 0..<60 { canvas.update(session: session, preview: preview, reduceMotion: true) }
        XCTAssertNil(canvas.preparation)
        XCTAssertEqual(canvas.ready?.byteCount, ready.byteCount)
        canvas.update(session: session, preview: preview, reduceMotion: false)
        XCTAssertEqual(canvas.frameActivity, .animation)
        XCTAssertNil(canvas.preparation)
        await session.shutdown()
    }

    @MainActor func testReduceMotionKeepsThirtyPreviewFramesStillAndManualInputAvailable() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        XCTAssertTrue(session.isFlying)
        session.startSelecting()
        XCTAssertFalse(session.isFlying)
        let editing = try XCTUnwrap(session.editing)
        let entity = try entity()
        let source = try Data(contentsOf: fixture.file)
        let projections = editing.projections
        projections.showEntity(entity)
        await projections.waitUntilIdle()
        let revision = projections.modelRevision
        XCTAssertNotNil(projections.model)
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
        }
        XCTAssertEqual(projections.orbit, orbit)
        XCTAssertFalse(projections.rotationPaused)
        let drag = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: .zero, mouseButton: .left))
        drag.setDoubleValueField(.mouseEventDeltaX, value: 16)
        drag.setDoubleValueField(.mouseEventDeltaY, value: 8)
        canvas.mouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: drag)))
        XCTAssertEqual(projections.orbit, orbit)
        let down = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left))
        canvas.mouseDown(with: try XCTUnwrap(NSEvent(cgEvent: down)))
        canvas.mouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: drag)))
        let up = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: .zero, mouseButton: .left))
        canvas.mouseUp(with: try XCTUnwrap(NSEvent(cgEvent: up)))
        XCTAssertNotEqual(projections.orbit.azimuth, orbit.azimuth)
        XCTAssertNotEqual(projections.orbit.elevation, orbit.elevation)
        let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 4, wheel2: 0, wheel3: 0))
        canvas.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: scroll)))
        XCTAssertNotEqual(projections.orbit.scale, orbit.scale)
        canvas.reduceMotion = false
        let manual = projections.orbit
        XCTAssertTrue(canvas.advanceMotion(at: 200))
        XCTAssertTrue(canvas.advanceMotion(at: 200.04))
        XCTAssertNotEqual(projections.orbit, manual)
        canvas.reduceMotion = true
        let stopped = projections.orbit
        for index in 0..<30 { XCTAssertFalse(canvas.advanceMotion(at: 300 + Double(index) / 30)) }
        XCTAssertEqual(projections.orbit, stopped)
        XCTAssertEqual(projections.modelRevision, revision)
        canvas.mouseDown(with: try XCTUnwrap(NSEvent(cgEvent: down)))
        projections.presentation.publish(projections.model)
        canvas.mouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: drag)))
        canvas.mouseUp(with: try XCTUnwrap(NSEvent(cgEvent: up)))
        XCTAssertEqual(projections.orbit, stopped)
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

    func testZombieUsesTheSameStaticGeometryForWorldAndPreview() throws {
        let materials = try TestResources.java1211Materials()
        let entity = try entity()
        let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
        let model = try SelectionModel.build(mesh, materials: materials)
        XCTAssertEqual(MemoryLayout<EntityPartTransform>.stride, 48)
        XCTAssertFalse(model.opaque.isEmpty)
        XCTAssertTrue(model.billboards.isEmpty)
        XCTAssertTrue(model.opaque.allSatisfy { RenderPreviewBillboard(UInt32($0.texture.w)) == 0 })
        let library = try XCTUnwrap(materials.objects)
        let arm = try XCTUnwrap(library.parts["ZOMBIE"])
        let anchor = try XCTUnwrap(ArticulatedModel.anchor(arm, name: "right_arm", data: entity.data))
        let shoulder = anchor * SIMD4<Float>(0, 0, 0, 1)
        let hand = anchor * SIMD4<Float>(0, 10, 0, 1)
        XCTAssertGreaterThan(abs(hand.z - shoulder.z), 8)
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
        let source = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let world = try ObjectMesher(library: library, materials: materials).attach(to: source, column: column)
        XCTAssertTrue(world.billboards.isEmpty)
        XCTAssertTrue(world.objects.allSatisfy { $0.billboardIndex == 0 })
        XCTAssertNotNil(try TerrainPacketCodec.encode(world))
        XCTAssertEqual(world.objects.count, mesh.faces.count)
        let origin = try EntityTree.block(entity.data).vector
        for (object, face) in zip(world.objects, mesh.faces) {
            for (point, expected) in zip(object.points, face.points) {
                XCTAssertEqual(SIMD3(point.x, point.y, point.z) - SIMD3<Float>(origin), expected)
            }
        }
        XCTAssertEqual(entity.data["Custom"], .long(42))
    }

    func testGPUModelIsIdenticalAcrossFrameTimes() async throws {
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
        func render(_ time: Double) async -> [UInt8] {
            let frame = ModelFrame(
                texture: texture, eye: ModelOrbit().eye(center: model.center, radius: model.radius, aspect: 1, projectionTangent: CameraSnapshot.tangent),
                center: model.center, aspect: 1, animatedTextures: false, time: time)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
            }
            var result = [UInt8](repeating: 0, count: 256 * 256 * 4)
            texture.getBytes(&result, bytesPerRow: 256 * 4, from: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0)
            return result
        }
        let first = await render(0)
        let later = await render(10)
        XCTAssertEqual(first, later)
        await renderer.finish()
    }
}
