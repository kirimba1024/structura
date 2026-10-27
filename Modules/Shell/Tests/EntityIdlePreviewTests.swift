import Analysis
import Assets
import Formats
import Meshing
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest
import Metal
import simd
import SwiftUI
@testable import Shell

final class EntityIdlePreviewTests: XCTestCase {
    @MainActor func testReduceMotionKeepsThirtyPreviewFramesStillAndManualInputAvailable() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),entity = try entity()
        let source = try Data(contentsOf: fixture.file),projections = editing.projections
        projections.showEntity(entity); await projections.waitUntilIdle()
        let model = try XCTUnwrap(projections.model),revision = projections.modelRevision
        XCTAssertFalse(model.motions.isEmpty)
        let host = NSHostingView(rootView: SelectionModelView(session: session,projections: projections).frame(width: 240,height: 200))
        host.frame = CGRect(x: 0,y: 0,width: 240,height: 200); host.layoutSubtreeIfNeeded()
        func findCanvas(in view: NSView) -> SelectionModelCanvas? {
            if let canvas = view as? SelectionModelCanvas { return canvas }
            return view.subviews.lazy.compactMap { findCanvas(in: $0) }.first
        }
        let canvas = try XCTUnwrap(findCanvas(in: host)),orbit = projections.orbit
        XCTAssertEqual(canvas.reduceMotion,NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        canvas.reduceMotion = true
        for index in 0..<30 {
            let time = 100+Double(index)/30
            XCTAssertFalse(canvas.advanceMotion(at: time))
            let motion = canvas.motion(at: time)
            XCTAssertEqual(motion.time,0); XCTAssertFalse(motion.textures); XCTAssertFalse(motion.entities); XCTAssertNil(motion.hurt)
        }
        XCTAssertEqual(projections.orbit,orbit); XCTAssertFalse(projections.rotationPaused)
        let drag = try XCTUnwrap(CGEvent(mouseEventSource: nil,mouseType: .leftMouseDragged,mouseCursorPosition: .zero,mouseButton: .left))
        drag.setDoubleValueField(.mouseEventDeltaX,value: 16); drag.setDoubleValueField(.mouseEventDeltaY,value: 8)
        canvas.mouseDragged(with: try XCTUnwrap(NSEvent(cgEvent: drag)))
        XCTAssertNotEqual(projections.orbit.azimuth,orbit.azimuth); XCTAssertNotEqual(projections.orbit.elevation,orbit.elevation)
        let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil,units: .line,wheelCount: 1,wheel1: 4,wheel2: 0,wheel3: 0))
        canvas.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: scroll)))
        XCTAssertNotEqual(projections.orbit.scale,orbit.scale)
        let playback = ModelPlayback(); playback.select(.hurt,at: 100); canvas.playback = playback
        XCTAssertNil(canvas.motion(at: 100.2).hurt); XCTAssertEqual(playback.clip,.hurt)
        canvas.playback = nil; canvas.reduceMotion = false
        let manual = projections.orbit
        XCTAssertTrue(canvas.advanceMotion(at: 200)); XCTAssertTrue(canvas.advanceMotion(at: 200.04))
        XCTAssertNotEqual(projections.orbit,manual); XCTAssertTrue(canvas.motion(at: 201).entities)
        canvas.reduceMotion = true
        let stopped = projections.orbit
        for index in 0..<30 { XCTAssertFalse(canvas.advanceMotion(at: 300+Double(index)/30)) }
        XCTAssertEqual(projections.orbit,stopped)
        XCTAssertEqual(projections.modelRevision,revision); XCTAssertEqual(entity.data["Custom"],.long(42))
        XCTAssertFalse(editing.statusModel.isDirty); XCTAssertEqual(try Data(contentsOf: fixture.file),source)
        await session.shutdown()
    }

    private func entity(leftHanded: Bool = false) throws -> WorldEntity {
        let data = try SNBT.decode("{id:'minecraft:zombie',UUID:[I;1,2,3,4],Pos:[0.5d,0d,0.5d],HandItems:[{id:'minecraft:diamond_sword',count:1},{}],ArmorItems:[{},{},{id:'minecraft:diamond_chestplate',count:1},{}],Custom:42L,LeftHanded:\(leftHanded ? "1b" : "0b")}")
        return try XCTUnwrap(WorldEntity.read(.list(type: 10,[data])).first)
    }

    func testIdleMotionIsPreparedOnceForThePreviewAndLeavesWorldPacketsStatic() throws {
        let materials = try TestResources.java1211Materials(),entity = try entity()
        let mesh = try SurfaceMesh.build(entity: entity,materials: materials),model = try SelectionModel.build(mesh,materials: materials)
        XCTAssertEqual(MemoryLayout<EntityPartMotion>.stride,32)
        XCTAssertGreaterThan(model.motions.count,0); XCTAssertLessThanOrEqual(model.motions.count,4)
        XCTAssertTrue(model.motions.allSatisfy(\.valid))
        XCTAssertTrue(model.opaque.contains { $0.texture.w >= 8 })
        let library = try XCTUnwrap(materials.objects),arm = try XCTUnwrap(library.parts["ZOMBIE"])
        let anchor = try XCTUnwrap(ArticulatedModel.anchor(arm,name: "right_arm",data: entity.data))
        let shoulder = anchor*SIMD4<Float>(0,0,0,1),hand = anchor*SIMD4<Float>(0,10,0,1)
        XCTAssertGreaterThan(abs(hand.z-shoulder.z),8)
        let column = ChunkColumn(address: .init(x: 0,z: 0),dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0,entities: [entity])
        let source = TerrainPacket(address: column.address,opaque: [],translucent: [],minimumY: 0,maximumY: 16,sourceFingerprint: 0,approximateStates: [])
        let world = try ObjectMesher(library: library,materials: materials).attach(to: source,column: column)
        XCTAssertTrue(world.motions.isEmpty); XCTAssertTrue(world.objects.allSatisfy { $0.motionIndex == 0 })
        XCTAssertNotNil(try TerrainPacketCodec.encode(world))
        let preview = try ObjectMesher(library: library,materials: materials).attach(to: source,column: column,animate: true)
        XCTAssertFalse(preview.motions.isEmpty); XCTAssertNil(try TerrainPacketCodec.encode(preview))
        XCTAssertEqual(entity.data["Custom"],.long(42))
    }

    func testGPUIdleAnimationChangesPixelsWithoutReplacingTheModelAndCanPause() async throws {
        let materials = try TestResources.java1211Materials(),entity = try entity(leftHanded: true)
        let model = try SelectionModel.build(SurfaceMesh.build(entity: entity,materials: materials),materials: materials)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice()),renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        try await renderer.setModel(model,revision: 1)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 256,height: 256,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = [.renderTarget,.shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        func render(_ time: Double,enabled: Bool,hurt: Float? = nil) async -> [UInt8] {
            let frame = ModelFrame(texture: texture,eye: ModelOrbit().eye(center: model.center,radius: model.radius,aspect: 1,projectionTangent: CameraSnapshot.tangent),center: model.center,aspect: 1,animatedTextures: false,animatedEntities: enabled,time: time,hurtProgress: hurt)
            await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in Task { await renderer.drawModel(frame) { done.resume() } } }
            var result = [UInt8](repeating: 0,count: 256*256*4)
            texture.getBytes(&result,bytesPerRow: 256*4,from: MTLRegionMake2D(0,0,256,256),mipmapLevel: 0)
            return result
        }
        let rest = await render(0,enabled: true),moving = await render(Double.pi/2/1.34,enabled: true)
        XCTAssertNotEqual(rest,moving)
        let paused = await render(4,enabled: false),later = await render(10,enabled: false)
        XCTAssertEqual(paused,later); XCTAssertEqual(paused,rest)
        let hurt = await render(0,enabled: false,hurt: 0.4)
        XCTAssertNotEqual(hurt,rest)
        let recovered = await render(0,enabled: false,hurt: 1)
        XCTAssertEqual(recovered,rest)
        await renderer.finish()
    }
}
