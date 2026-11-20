import AppKit
import Assets
import Editing
import Formats
import Meshing
import Metal
import PixelUI
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class SceneEntityAnimationTests: XCTestCase {
    func testOrdinarySceneEntryTargetsOneEntityAndNeverChangesSavedData() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:blaze")
        defer { fixture.remove() }
        var value = fixture.value
        value.entities = try (value.entities ?? []).map { entity in
            guard case .compound(var fields) = entity else { throw WorldError.invalid("Expected a creature") }
            fields["Health"] = .float(20)
            return .compound(fields)
        }
        try StructureFormat.write(value, to: fixture.file)
        let disk = try Data(contentsOf: fixture.file)
        let materials = try TestResources.java1211Materials()
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        session.choosePointerTool(.select)
        session.input.prefersLook = false
        let editing = try XCTUnwrap(session.editing)
        XCTAssertNil(editing.isolation)
        let entities = try WorldEntity.read(.list(type: 10, value.entities ?? []))
        let first = try XCTUnwrap(entities.first)
        let second = try XCTUnwrap(entities.last)
        editing.select(first)
        await editing.waitForSelection()
        let before = await editing.document.snapshot().stateDigest
        session.sceneAnimation.prepare(in: session)
        await session.sceneAnimation.work.wait()
        let ready = try XCTUnwrap(session.sceneAnimation.ready, session.sceneAnimation.failure ?? "No animation was prepared")
        XCTAssertGreaterThan(ready.terrain.byteCount, 0)
        XCTAssertLessThan(ready.terrain.byteCount, 4 << 20)
        let firstKey = try EntityTree.digest(EntityTree.renderNode(first.data))
        XCTAssertEqual(ready.key, firstKey)
        XCTAssertEqual(ModelPlayback.clips(entity: first, animationReady: true, reduceMotion: true), [.still])
        session.selectSceneEntityClip(.idle)
        XCTAssertEqual(session.modelPlayback.entityKey(in: editing), firstKey)
        session.toggleSelectionActions()
        XCTAssertNotNil(session.currentSelectionActions)
        session.closeSelectionActions()
        XCTAssertEqual(session.modelPlayback.clip, .idle)
        XCTAssertEqual(session.sceneAnimation.ready?.key, firstKey)
        let viewport = MetalViewport(session: session)
        let texture = try makeTexture(XCTUnwrap(session.device), size: 64)
        let camera = CameraSnapshot(position: first.position + SIMD3(0, 1, -6), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
        let active = viewport.sceneFrame(texture: texture, camera: camera)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertTrue(active.animatedEntities)
            XCTAssertEqual(active.animatedEntity?.key, firstKey)
        }
        session.modelPlayback.seek(0.7)
        let paused = viewport.sceneFrame(texture: texture, camera: camera)
        XCTAssertEqual(paused.entityTime ?? 0, 0.7, accuracy: 0.001)
        XCTAssertFalse(session.modelPlayback.isAnimating(in: editing))
        session.selectSceneEntityClip(.hurt)
        session.modelPlayback.seek(0.2)
        let hurt = viewport.sceneFrame(texture: texture, camera: camera)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { XCTAssertEqual(hurt.hurtEntityKey, firstKey) }
        session.selectSceneEntityClip(.idle)
        editing.select(second)
        XCTAssertNil(session.modelPlayback.entityKey(in: editing))
        XCTAssertFalse(viewport.sceneFrame(texture: texture, camera: camera).animatedEntities)
        session.sceneAnimation.prepare(in: session)
        editing.select(first)
        session.sceneAnimation.prepare(in: session)
        await session.sceneAnimation.work.wait()
        XCTAssertEqual(session.sceneAnimation.ready?.key, firstKey)
        let after = await editing.document.snapshot().stateDigest
        XCTAssertEqual(before, after)
        XCTAssertTrue(editing.statusModel.history.entries.allSatisfy { !$0.canInspect && !$0.countsBlocks })
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        session.modelPlayback.select(.still)
        let host = NSHostingView(rootView: SceneEntityAnimationButton(session: session, editing: editing))
        host.frame = CGRect(x: 0, y: 0, width: 28, height: 28)
        await waitForLayout(host)
        let hints = descendants(host).compactMap { $0 as? HoverHintTarget }
        XCTAssertEqual(hints.filter { $0.accessibilityHelp()?.hasPrefix("Entity animation · Still") == true }.count, 1)
        XCTAssertEqual(host.fittingSize, CGSize(width: 28, height: 28))
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("scene-entity-animation-button.png"))
        }
        await session.shutdown()
        XCTAssertNil(session.sceneAnimation.ready)
    }

    func testPassengerScenePlaybackUsesVehicleContextWithoutChangingTheSavedTree() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:skeleton")
        defer { fixture.remove() }
        var value = fixture.value
        let child = try XCTUnwrap(value.entities?.first)
        let position = try EntityTree.position(child)
        let horse: NBT = .compound([
            "id": .string("minecraft:horse"), "UUID": .ints([9, 8, 7, 6]),
            "Pos": .list(type: 6, [.double(position.x), .double(position.y), .double(position.z)]),
            "Rotation": .list(type: 5, [.float(90), .float(0)]), "Passengers": .list(type: 10, [child]),
        ])
        value.entities = [horse]
        try StructureFormat.write(value, to: fixture.file)
        let disk = try Data(contentsOf: fixture.file)
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        let rider = try XCTUnwrap(WorldEntity.read(.list(type: 10, [horse])).last)
        editing.select(rider)
        await editing.waitForSelection()
        let before = await editing.document.snapshot().stateDigest
        session.sceneAnimation.prepare(in: session)
        await session.sceneAnimation.work.wait()
        let ready = try XCTUnwrap(session.sceneAnimation.ready, session.sceneAnimation.failure ?? "Passenger animation unavailable")
        XCTAssertEqual(ready.key, try EntityTree.renderKey(rider))
        XCTAssertNotEqual(ready.key, try EntityTree.digest(EntityTree.renderNode(child)))
        session.selectSceneEntityClip(.walk)
        XCTAssertEqual(session.modelPlayback.entityKey(in: editing), ready.key)
        session.modelPlayback.seek(0.25)
        XCTAssertEqual(session.modelPlayback.clip, .walk)
        let after = await editing.document.snapshot().stateDigest
        XCTAssertEqual(before, after)
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        session.modelPlayback.select(.still)
    }

    func testGPUOnlyAnimatesTheSelectedCreatureAcrossColumnsAndInIsolate() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        for (kind, clip) in [("blaze", EntityAnimationID.idle), ("cow", .walk)] {
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            let entities = (0..<3).map { index -> WorldEntity in
                let x = [3.0, 8, 19][index]
                let data = NBT.compound([
                    "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, Int32(index)]), "Pos": .list(type: 6, [.double(x), .double(1), .double(2)]),
                    "Health": .float(20), "Foreign": .long(42),
                ])
                return WorldEntity(id: "minecraft:" + kind, position: SIMD3(x, 1, 2), yaw: 0, data: data)
            }
            let objects = try XCTUnwrap(materials.objects)
            func packet(_ entities: [WorldEntity], address: ColumnAddress, animate: Bool) throws -> TerrainPacket {
                let column = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
                let empty = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
                return try ObjectMesher(library: objects, materials: materials).attach(to: empty, column: column, animate: animate)
            }
            let addresses: [ColumnAddress] = [.init(x: 0, z: 0), .init(x: 1, z: 0)]
            let still = try [
                packet(Array(entities.prefix(2)), address: addresses[0], animate: false), packet([entities[2]], address: addresses[1], animate: false),
            ]
            _ = await renderer.retain(Set(addresses), revision: 1)
            _ = try await renderer.install(still, documentRevision: 0)
            let selected = try packet([entities[0]], address: addresses[0], animate: true)
            let ready = try await renderer.prepareIsolation([selected])
            let all = try await renderer.prepareIsolation([
                packet(Array(entities.prefix(2)), address: addresses[0], animate: true), packet([entities[2]], address: addresses[1], animate: true),
            ])
            let key = try EntityTree.digest(EntityTree.renderNode(entities[0].data))
            let target = try makeTexture(device, size: 256)
            let camera = CameraSnapshot(position: SIMD3(11, 7, 23), forward: simd_normalize(SIMD3(0, -4.5, -21)), aspect: 1, inputAt: nil)
            var base = DrawableFrame(texture: target, camera: camera)
            base.entityClip = clip
            base.view.animatedTextures = false
            base.view.savedLighting = false
            base.view.distanceFog = false
            base.view.clouds = false
            base.view.weather = false
            func render(_ frame: DrawableFrame) async -> [UInt8] {
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task {
                        await renderer.draw(frame) { _, error in
                            XCTAssertNil(error)
                            done.resume()
                        }
                    }
                }
                var bytes = [UInt8](repeating: 0, count: 256 * 256 * 4)
                target.getBytes(&bytes, bytesPerRow: 256 * 4, from: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0)
                return bytes
            }
            let points = selected.objects.flatMap(\.points).compactMap { camera.project(SIMD3(Double($0.x), Double($0.y), Double($0.z))) }
            let xs = points.map { CGFloat($0.x + 1) * 128 }
            let ys = points.map { CGFloat(1 - $0.y) * 128 }
            let exclusion = CGRect(
                x: try XCTUnwrap(xs.min()), y: try XCTUnwrap(ys.min()), width: try XCTUnwrap(xs.max()) - XCTUnwrap(xs.min()),
                height: try XCTUnwrap(ys.max()) - XCTUnwrap(ys.min())
            ).insetBy(dx: -8, dy: -8)
            for isolate in [false, true] {
                var frame = base
                if isolate {
                    frame.isolation = BlockSelection(.init(x: -1, y: -1, z: -1), .init(x: 32, y: 20, z: 16))
                    frame.isolatedTerrain = all
                }
                let baseline = await render(frame)
                frame.animatedEntities = true
                frame.animatedEntity = AnimatedSceneEntity(key: key, terrain: ready)
                frame.entityTime = 0
                let first = await render(frame)
                frame.entityTime = 0.7
                let second = await render(frame)
                XCTAssertTrue(first != second, "\(kind), Isolate=\(isolate): selected frames must differ")
                let paused = await render(frame)
                XCTAssertEqual(paused, second)
                var compared = 0
                var changed = 0
                for y in 0..<256 {
                    for x in 0..<256 {
                        let offset = (y * 256 + x) * 4
                        if !exclusion.contains(CGPoint(x: x, y: y)) {
                            XCTAssertEqual(
                                Array(second[offset..<offset + 4]), Array(baseline[offset..<offset + 4]), "Unselected scene at \(x),\(y), Isolate=\(isolate)")
                            compared += 1
                        } else if second[offset..<offset + 4] != first[offset..<offset + 4] {
                            changed += 1
                        }
                    }
                }
                XCTAssertGreaterThan(compared, 256 * 256 / 2)
                XCTAssertGreaterThan(changed, 10)
                frame.animatedEntities = false
                frame.animatedEntity = nil
                let stopped = await render(frame)
                XCTAssertEqual(stopped, baseline)
                frame.hurtEntityKey = key
                frame.hurtProgress = 0.4
                let hurt = await render(frame)
                XCTAssertNotEqual(hurt, baseline)
            }
            await renderer.finish()
        }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func makeTexture(_ device: any MTLDevice, size: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }
}
