import Analysis
import Metal
import PixelUI
import Rendering
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ModelMotionIsolationTests: XCTestCase {
    func testRotationAndTextureSwitchesDoNotStopCreatureMotion() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let projections = try XCTUnwrap(session.editing?.projections)
        let data = NBT.compound(["id": .string("minecraft:blaze"), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])])
        projections.showEntity(WorldEntity(id: "minecraft:blaze", position: .zero, yaw: 0, data: data))
        await projections.waitUntilIdle()
        let model = try XCTUnwrap(projections.model)
        XCTAssertFalse(model.motions.isEmpty)
        let canvas = SelectionModelCanvas(session: session, presentation: projections.presentation)
        canvas.reduceMotion = false
        projections.rotationPaused = true
        session.viewOptions.animatedTextures = false
        XCTAssertFalse(canvas.advanceMotion(at: 100))
        XCTAssertFalse(canvas.motion(at: 101).textures)
        XCTAssertTrue(canvas.motion(at: 101).entities)
        XCTAssertEqual(canvas.frameActivity, .animation)
        canvas.reduceMotion = true
        XCTAssertFalse(canvas.motion(at: 102).entities)
        XCTAssertEqual(canvas.motion(at: 102).entityTime, 0)
        await session.shutdown()
    }

    func testPausedCreatureTimeDoesNotFreezeTextureTime() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let projections = try XCTUnwrap(session.editing?.projections)
        let canvas = SelectionModelCanvas(session: session, presentation: projections.presentation)
        canvas.reduceMotion = false
        let playback = ModelPlayback()
        playback.select(.idle, at: 100)
        playback.toggle(at: 101)
        canvas.playback = playback
        XCTAssertEqual(canvas.motion(at: 105).entityTime, 1)
        XCTAssertEqual(canvas.motion(at: 105).time, 105)
        XCTAssertEqual(canvas.motion(at: 106).entityTime, 1)
        XCTAssertEqual(canvas.motion(at: 106).time, 106)
        playback.seek(3, at: 107)
        XCTAssertEqual(canvas.motion(at: 108).entityTime, 3)
        XCTAssertEqual(canvas.motion(at: 108).time, 108)
        await session.shutdown()
    }

    func testModelFrameDoesNotInferCreatureAnimationFromTextureAnimation() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let texture = try XCTUnwrap(
            device.makeTexture(descriptor: MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)))
        let frame = ModelFrame(texture: texture, eye: .init(0, 0, -1), center: .zero, aspect: 1, animatedTextures: true)
        XCTAssertFalse(frame.animatedEntities)
        let moving = ModelFrame(
            texture: texture, eye: .init(0, 0, -1), center: .zero, aspect: 1, animatedTextures: false, animatedEntities: true, time: 100, entityTime: 2)
        XCTAssertTrue(moving.animatedEntities)
        XCTAssertFalse(moving.animatedTextures)
        XCTAssertEqual(moving.time, 100)
        XCTAssertEqual(moving.entityTime, 2)
    }
}
