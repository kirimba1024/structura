import AppKit
import Assets
import Editing
import Formats
import Meshing
import Metal
import Observation
import PixelUI
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class EffectSceneContinuityTests: XCTestCase {
    func testActualEffectVisibilityControlsCadenceAndPlaybackWakesTheCachedBackdrop() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        do {
            let editing = try XCTUnwrap(session.editing)
            let renderer = try XCTUnwrap(session.renderer)
            if let coordinator = session.coordinator { await coordinator.finish(flushCache: false) }
            session.choosePointerTool(.select)
            session.startSelecting()
            session.input.active = true
            session.input.prefersLook = false
            session.viewOptions.animatedTextures = false
            session.viewOptions.clouds = false
            session.viewOptions.weatherMode = .clear
            session.viewOptions.effectPreviews = true
            let view = MetalViewport(session: session)
            view.frame = CGRect(x: 0, y: 0, width: 320, height: 240)
            let texture = try texture(renderer.device)
            let camera = camera()
            XCTAssertTrue(session.showsScene)
            XCTAssertEqual(view.frameActivity, .onDemand)
            let cloud = try effect("area_effect_cloud")
            var column = packet()
            column.effects = [cloud]
            _ = await renderer.retain([column.address], revision: 1)
            _ = try await renderer.install(column)
            _ = try await render(view.sceneFrame(texture: texture, camera: camera), with: renderer)
            await view.updateEffectActivity(from: renderer)
            let animation: MetalFrameActivity = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .onDemand : .animation
            XCTAssertEqual(view.frameActivity, animation)
            await observeActivity(view) { session.effectPlayback.toggle() }
            XCTAssertEqual(view.frameActivity, .onDemand)
            let paused = view.sceneFrame(texture: texture, camera: camera).effectTime
            XCTAssertEqual(view.sceneFrame(texture: texture, camera: camera).effectTime, paused)
            await observeActivity(view) { session.effectPlayback.restart() }
            XCTAssertEqual(view.sceneFrame(texture: texture, camera: camera).effectTime, 0)
            await observeActivity(view) { session.effectPlayback.toggle() }
            XCTAssertEqual(view.frameActivity, animation)
            session.viewOptions.effectPreviews = false
            XCTAssertEqual(view.frameActivity, .onDemand)
            _ = try await render(view.sceneFrame(texture: texture, camera: camera), with: renderer)
            await view.updateEffectActivity(from: renderer)
            session.viewOptions.effectPreviews = true
            XCTAssertEqual(view.frameActivity, .onDemand)
            _ = try await render(view.sceneFrame(texture: texture, camera: camera), with: renderer)
            await view.updateEffectActivity(from: renderer)
            XCTAssertEqual(view.frameActivity, animation)
            let away = CameraSnapshot(position: SIMD3(1000, 5, 1000), forward: SIMD3(0, 0, 1), aspect: 4 / 3, inputAt: nil)
            _ = try await render(view.sceneFrame(texture: texture, camera: away), with: renderer)
            await view.updateEffectActivity(from: renderer)
            XCTAssertEqual(view.frameActivity, .onDemand)
            _ = try await renderer.install(packet())
            _ = try await render(view.sceneFrame(texture: texture, camera: camera), with: renderer)
            await view.updateEffectActivity(from: renderer)
            XCTAssertEqual(view.frameActivity, .onDemand)
            let preview = try await renderer.preparePreview(PreviewGeometry(vertices: [], origin: .zero, changedCells: 1, effects: [cloud]))
            var shown = view.sceneFrame(texture: texture, camera: camera)
            shown.preview = try XCTUnwrap(preview)
            _ = try await render(shown, with: renderer)
            await view.updateEffectActivity(from: renderer)
            XCTAssertEqual(view.frameActivity, animation)
            let other = try MetalRenderer(device: renderer.device, materials: TestResources.materials(), openedAt: 0)
            await view.updateEffectActivity(from: other)
            XCTAssertEqual(view.frameActivity, animation, "An old renderer changed the current effect cadence")
            await other.finish()
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
            editing.select(entity)
            await editing.waitForSelection()
            session.openDataEditor(entities: true)
            await editing.waitForDataChange()
            await session.environment.waitUntilIdle()
            XCTAssertFalse(session.showsScene)
            session.effectPlayback.toggle()
            XCTAssertNotNil(view.presentationFrame(texture: texture, camera: camera))
            XCTAssertNil(view.presentationFrame(texture: texture, camera: camera))
            for change in [0, 1, 2] {
                await observeActivity(view) {
                    if change == 0 { session.effectPlayback.restart() }
                    if change == 1 { session.effectPlayback.toggle() }
                    if change == 2 { session.effectPlayback.restoreHistory(session.effectPlayback.historyState) }
                }
                XCTAssertEqual(view.frameActivity, .onDemand)
                XCTAssertNotNil(view.presentationFrame(texture: texture, camera: camera))
                XCTAssertNil(view.presentationFrame(texture: texture, camera: camera))
            }
            XCTAssertEqual(editing.documentRevision, 0)
            XCTAssertFalse(editing.statusModel.isDirty)
        } catch {
            await session.shutdown()
            throw error
        }
        await session.shutdown()
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
    }

    func testNativeCreatureClipsDoNotRepeatEffectsAcrossTerrainPreviewAndIsolation() async throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .profile)
        let texture = try texture(device)
        let cows = try WorldEntity.read(
            .list(
                type: 10,
                [2.0, 14.0].enumerated().map { index, x in
                    .compound([
                        "id": .string("minecraft:cow"), "UUID": .ints([1, 2, 3, Int32(index)]),
                        "Pos": .list(type: 6, [.double(x), .double(0), .double(8)]), "Foreign": .long(9),
                    ])
                }))
        let mesher = ObjectMesher(library: models, materials: materials)
        func mesh(_ entities: [WorldEntity], animate: Bool = false) throws -> TerrainPacket {
            try mesher.attach(
                to: packet(),
                column: ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities),
                animate: animate)
        }
        do {
            let base = try mesh(cows)
            XCTAssertFalse(base.objects.isEmpty)
            var animated: [AnimatedSceneEntity] = []
            for cow in cows {
                let packet = try mesh([cow], animate: true)
                XCTAssertFalse(packet.motions.isEmpty)
                let terrain = try await renderer.prepareIsolation([packet])
                animated.append(try AnimatedSceneEntity(key: EntityTree.renderKey(cow), terrain: terrain))
            }
            _ = await renderer.retain([base.address], revision: 1)
            let extent = BlockSelection(.zero, .init(x: 15, y: 31, z: 15))
            for identifier in ["area_effect_cloud", "lightning_bolt", "firework_rocket"] {
                let source = try effect(identifier)
                var terrain = base
                terrain.effects = [source]
                _ = try await renderer.install(terrain)
                let isolated = try await renderer.prepareIsolation([terrain])
                var replacement = PreviewGeometry(vertices: [], origin: .zero, changedCells: 1, effects: [source.translated(SIMD3(0, 1, 0))])
                replacement.replacedEntities = [source.key]
                let prepared = try await renderer.preparePreview(replacement)
                let preview = try XCTUnwrap(prepared)
                for isolate in [false, true] {
                    for replacing in [false, true] {
                        var frame = frame(texture)
                        frame.isolation = isolate ? extent : nil
                        frame.isolatedTerrain = isolate ? isolated : nil
                        frame.preview = replacing ? preview : nil
                        var hidden = frame
                        hidden.view.effectPreviews = false
                        let without = try await render(hidden, with: renderer, count: 0)
                        let expected = try await render(frame, with: renderer, count: 1)
                        let pixels = effectPixels(expected, excluding: without, width: texture.width)
                        XCTAssertGreaterThan(pixels.count, 1, identifier)
                        for target in animated {
                            for clip in [EntityAnimationID.idle, .walk, .hurt] {
                                frame.animatedEntities = true
                                frame.animatedEntity = target
                                frame.entityClip = clip
                                frame.entityTime = 0.17
                                frame.entityClipTime = 0.17
                                frame.hurtEntityKey = clip == .hurt ? target.key : nil
                                frame.hurtProgress = clip == .hurt ? 0.5 : nil
                                let actual = try await render(frame, with: renderer, count: 1)
                                XCTAssertTrue(pixels.allSatisfy { expected[$0] == actual[$0] }, "\(identifier) \(clip) isolate=\(isolate) preview=\(replacing)")
                            }
                        }
                    }
                }
                var filtered = frame(texture)
                filtered.animatedEntities = true
                filtered.animatedEntity = animated[0]
                filtered.visibleEntityKeys = Set(animated.map(\.key))
                _ = try await render(filtered, with: renderer, count: 0)
                filtered.visibleEntityKeys = nil
                filtered.isolation = extent
                _ = try await render(filtered, with: renderer, count: 0)
                let moved = try effect(identifier, height: 2, color: 0x00ff00)
                var onlyEffect = packet()
                onlyEffect.effects = [moved]
                let ready = try await renderer.prepareIsolation([onlyEffect])
                var reference = frame(texture)
                reference.isolation = extent
                reference.isolatedTerrain = ready
                var hidden = reference
                hidden.view.effectPreviews = false
                let without = try await render(hidden, with: renderer, count: 0)
                let expected = try await render(reference, with: renderer, count: 1)
                let pixels = effectPixels(expected, excluding: without, width: texture.width)
                XCTAssertGreaterThan(pixels.count, 1)
                var selected = frame(texture)
                selected.animatedEntities = true
                selected.animatedEntity = .init(key: source.key, terrain: ready)
                let actual = try await render(selected, with: renderer, count: 1)
                XCTAssertTrue(pixels.allSatisfy { expected[$0] == actual[$0] }, "The selected geometry's effect was replaced with the terrain source")
            }
            XCTAssertTrue(cows.allSatisfy { $0.data["Foreign"] == .long(9) })
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
    }

    func testUnmaskedPreviewCopiesKeepTheirOriginalAndRepeatedPositions() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: TestResources.materials(), openedAt: 0, diagnostics: .profile)
        let texture = try texture(device)
        do {
            _ = await renderer.retain([packet().address], revision: 1)
            for identifier in ["area_effect_cloud", "lightning_bolt", "firework_rocket"] {
                let source = try effect(identifier)
                var terrain = packet()
                terrain.effects = [source]
                _ = try await renderer.install(terrain)
                var geometry = PreviewGeometry(
                    vertices: [], origin: .zero, changedCells: 2,
                    effects: [source.translated(SIMD3(-2, 1, 0)), source.translated(SIMD3(2, 1, 0))])
                var shown = frame(texture)
                shown.preview = try await renderer.preparePreview(geometry)
                XCTAssertNotNil(shown.preview)
                _ = try await render(shown, with: renderer, count: 3)
                geometry.replacedEntities = [source.key]
                shown.preview = try await renderer.preparePreview(geometry)
                _ = try await render(shown, with: renderer, count: 2)
            }
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
    }

    private func observeActivity(_ view: MetalViewport, change: () -> Void) async {
        let changed = expectation(description: "Playback invalidates the activity observation")
        withObservationTracking {
            _ = view.frameActivity
        } onChange: {
            changed.fulfill()
        }
        change()
        await fulfillment(of: [changed], timeout: 1)
    }

    private func packet() -> TerrainPacket {
        TerrainPacket(address: .init(x: 0, z: 0), opaque: [], translucent: [], minimumY: 0, maximumY: 32, sourceFingerprint: 0, approximateStates: [])
    }

    private func effect(_ identifier: String, height: Double = 1, color: Int32 = 0x9955dd) throws -> EntityEffect {
        let data: NBT = .compound([
            "id": .string("minecraft:" + identifier), "UUID": .ints([4, 5, 6, 7]),
            "Pos": .list(type: 6, [.double(8), .double(height), .double(8)]), "Radius": .float(2), "Color": .int(color), "Foreign": .long(19),
        ])
        return try XCTUnwrap(EntityEffect.read(XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)))
    }

    private func camera() -> CameraSnapshot {
        CameraSnapshot(position: SIMD3(8, 4, -2), forward: simd_normalize(SIMD3(0, -0.15, 1)), aspect: 4 / 3, inputAt: nil)
    }

    private func frame(_ texture: any MTLTexture) -> DrawableFrame {
        var frame = DrawableFrame(texture: texture, camera: camera())
        frame.time = 0
        frame.effectTime = 0.3
        frame.view.animatedTextures = false
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        return frame
    }

    private func texture(_ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func render(_ frame: DrawableFrame, with renderer: MetalRenderer, count: Int? = nil) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        if let count {
            let last = await renderer.recordedFrames(since: 0).last
            XCTAssertEqual(last?.effectEmitters, count)
        }
        var pixels = [UInt8](repeating: 0, count: frame.texture.width * frame.texture.height * 4)
        frame.texture.getBytes(
            &pixels, bytesPerRow: frame.texture.width * 4, from: MTLRegionMake2D(0, 0, frame.texture.width, frame.texture.height), mipmapLevel: 0)
        return pixels
    }

    private func effectPixels(_ shown: [UInt8], excluding hidden: [UInt8], width: Int) -> [Int] {
        stride(from: 0, to: shown.count, by: 4).filter { offset in
            (width / 3..<(width * 2 / 3)).contains(offset / 4 % width) && (0..<4).contains { shown[offset + $0] != hidden[offset + $0] }
        }.flatMap { offset in (0..<4).map { offset + $0 } }
    }
}
