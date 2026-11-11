import Assets
import Formats
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class HurtTargetTests: XCTestCase {
    func testSceneHurtWithoutAnEntityTargetLeavesEveryPixelUnchanged() async throws {
        let fixture = try await HurtTargetScene()
        let still = await fixture.image(fixture.frame)
        var hurt = fixture.frame
        hurt.hurtProgress = 0.4
        let actual = await fixture.image(hurt)
        XCTAssertEqual(actual, still)
        await fixture.renderer.finish()
    }

    func testOnlyTheNamedRangeChangesAndHiddenMissingWorldAndPreviewTargetsStayStill() async throws {
        let fixture = try await HurtTargetScene()
        let still = await fixture.image(fixture.frame)
        for key in fixture.keys {
            var missing = fixture.frame
            missing.visibleEntityKeys = Set(fixture.keys).subtracting([key])
            let without = await fixture.image(missing)
            var hurt = fixture.frame
            hurt.hurtProgress = 0.4
            hurt.hurtEntityKey = key
            let actual = await fixture.image(hurt)
            var changed = 0
            for offset in stride(from: 0, to: still.count, by: 4) {
                if Array(still[offset..<offset + 4]) != Array(without[offset..<offset + 4]) {
                    changed += 1
                    XCTAssertEqual(Array(actual[offset..<offset + 4]), [178, 178, 255, 255])
                } else {
                    XCTAssertEqual(Array(actual[offset..<offset + 4]), Array(still[offset..<offset + 4]))
                }
            }
            XCTAssertGreaterThan(changed, 100)
            missing.hurtProgress = 0.4
            missing.hurtEntityKey = key
            let hiddenHurt = await fixture.image(missing)
            XCTAssertEqual(hiddenHurt, without)
            hurt.hurtProgress = 1
            let ended = await fixture.image(hurt)
            XCTAssertEqual(ended, still)
        }
        var unknown = fixture.frame
        unknown.hurtProgress = 0.4
        unknown.hurtEntityKey = Data([99])
        let missingTarget = await fixture.image(unknown)
        XCTAssertEqual(missingTarget, still)
        unknown.hurtEntityKey = fixture.keys[1]
        unknown.isolation = nil
        unknown.isolatedTerrain = nil
        let world = await fixture.image(unknown)
        var expected = fixture.frame
        expected.hurtProgress = 0.4
        expected.hurtEntityKey = fixture.keys[1]
        let selectedHurt = await fixture.image(expected)
        XCTAssertEqual(world, selectedHurt)
        let geometry = PreviewGeometry(vertices: [], origin: .zero, changedCells: 0, replacedEntities: [fixture.keys[1]])
        var preview = fixture.frame
        preview.preview = try await fixture.renderer.preparePreview(geometry)
        let masked = await fixture.image(preview)
        XCTAssertNotEqual(masked, still)
        preview.hurtProgress = 0.4
        preview.hurtEntityKey = fixture.keys[1]
        let previewHurt = await fixture.image(preview)
        XCTAssertEqual(previewHurt, masked)
        await fixture.renderer.finish()
    }

    func testSelectionGenerationOwnsTheReactionAndReplayKeepsTheSameAddress() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:skeleton")
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try XCTUnwrap(root.editing)
        let source = try Data(contentsOf: fixture.file)
        original.select(BlockSelection(.zero, .init(x: 7, y: 3, z: 7)))
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let session = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        let snapshot = AsyncTestCheckpoint(try await editing.document.column(.init(x: 0, z: 0)))
        let entities = (snapshot.value?.entities ?? []).sorted { $0.position.x < $1.position.x }
        XCTAssertEqual(entities.count, 2)
        let first = try XCTUnwrap(entities.first)
        let second = try XCTUnwrap(entities.last)
        XCTAssertEqual(first.id, second.id)
        XCTAssertNotEqual(EntityIdentity(first.data), EntityIdentity(second.data))
        editing.select(first)
        await editing.waitForSelection()
        let revision = editing.projections.modelRevision
        session.selectModelClip(.hurt, modelRevision: revision)
        await session.modelPlayback.preparation.wait()
        let key = try EntityTree.digest(EntityTree.renderNode(first.data))
        XCTAssertEqual(session.modelPlayback.hurtKey(in: editing), key)
        XCTAssertNil(session.modelPlayback.hurtKey(in: original))
        XCTAssertNotNil(session.modelPlayback.modelHurtProgress(in: editing, revision: revision, at: 0))
        XCTAssertNil(session.modelPlayback.modelHurtProgress(in: editing, revision: revision + 1, at: 0))
        session.modelPlayback.seek(0.25)
        let texture = try SceneCapture.texture(in: session)
        let viewport = MetalViewport(session: session)
        let camera = CameraSnapshot(position: .init(3, 2, -6), forward: .init(0, 0, 1), aspect: 1.6, inputAt: nil)
        XCTAssertEqual(viewport.sceneFrame(texture: texture, camera: camera).hurtEntityKey, key)
        session.modelPlayback.seek(ModelPlayback.hurtDuration)
        session.modelPlayback.toggle()
        XCTAssertEqual(session.modelPlayback.hurtKey(in: editing), key)
        editing.select(second)
        XCTAssertNil(viewport.sceneFrame(texture: texture, camera: camera).hurtProgress)
        editing.select(first)
        XCTAssertNil(viewport.sceneFrame(texture: texture, camera: camera).hurtEntityKey)
        session.selectModelClip(.hurt)
        await session.modelPlayback.preparation.wait()
        XCTAssertEqual(session.modelPlayback.hurtKey(in: editing), key)
        session.modelPlayback.select(.still)
        XCTAssertNil(session.modelPlayback.target)
        XCTAssertFalse(editing.statusModel.isDirty)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        let after = AsyncTestCheckpoint(try await editing.document.column(.init(x: 0, z: 0)))
        XCTAssertEqual(after.value?.entities, snapshot.value?.entities)
        await root.shutdown()
    }

    func testLatePreparationCannotFollowSelectionABAOrRestartAfterStop() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entities = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
        let first = try XCTUnwrap(entities.first)
        let second = try XCTUnwrap(entities.last)
        editing.select(first)
        for stopping in [false, true] {
            let entered = expectation(description: "Existing preview worker is occupied")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let pool = editing.previewPool
            let blocker = Task {
                try await pool.run {
                    entered.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [entered], timeout: 5)
            session.selectModelClip(.hurt)
            if stopping {
                session.stop()
            } else {
                editing.select(second)
                editing.select(first)
            }
            release.signal()
            try await blocker.value
            await session.modelPlayback.preparation.wait()
            XCTAssertEqual(session.modelPlayback.clip, .still)
            XCTAssertNil(session.modelPlayback.target)
        }
        XCTAssertFalse(editing.statusModel.isDirty)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }
}

@MainActor private final class HurtTargetScene {
    let renderer: MetalRenderer
    let frame: DrawableFrame
    let keys = [Data([1]), Data([2]), Data([3])]

    init() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let atlas = ObjectAtlas(width: 1, height: 1, pixels: [255, 255, 255, 255], tiles: [:])
        let objects = ObjectModels(
            glyphs: [:], atlas: atlas, fingerprint: Data([1]), version: "fixture", creatures: [:], models: [:], blocks: [:], bakedBlocks: [:], properties: [:])
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "fixture", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["fixture": 0], objects: objects)
        renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 384, height: 192, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let quads = (0..<4).map { index in
            let x = Float(index) * 1.5
            let quad = ObjectQuad(
                points: [.init(x, 0, 0), .init(x, 1, 0), .init(x + 1, 1, 0), .init(x + 1, 0, 0)], uv: [.zero, .init(0, 1), .init(1, 1), .init(1, 0)])
            return index == 0 ? quad : quad.creature()
        }
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        let packet = TerrainPacket(
            address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [], objects: quads,
            entityRanges: keys.enumerated().map { .init(key: $0.element, quads: ($0.offset + 1)..<($0.offset + 2)) })
        _ = try await renderer.install(packet)
        var frame = DrawableFrame(texture: texture, camera: CameraSnapshot(position: .init(2.75, 0.5, -5), forward: .init(0, 0, 1), aspect: 2, inputAt: nil))
        frame.isolation = BlockSelection(.zero, .init(x: 6, y: 15, z: 0))
        frame.isolatedTerrain = try await renderer.prepareIsolation([packet])
        frame.view.faceShading = false
        frame.view.ambientOcclusion = false
        frame.view.savedLighting = false
        frame.view.distanceFog = false
        frame.view.animatedTextures = false
        frame.time = 0
        self.frame = frame
    }

    func image(_ frame: DrawableFrame) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        let texture = frame.texture
        var value = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&value, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return value
    }
}
