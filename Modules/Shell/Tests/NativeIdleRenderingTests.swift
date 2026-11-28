import Analysis
import Assets
import Dispatch
import Foundation
import Meshing
import Metal
import RenderStyle
import Rendering
import Streaming
import TestSupport
import WorldModel
import XCTest
import simd

final class NativeIdleRenderingTests: XCTestCase {
    func testIdleUsesTheSameMatricesInGPUPreviewAndIsolateAndStillRemainsStatic() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let size = 160
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let objects = try XCTUnwrap(materials.objects)
        let kinds = objects.creatures.keys.sorted()
        XCTAssertEqual(kinds.count, 84)
        let humanoidKinds: Set<String> = [
            "enderman", "zombie", "husk", "drowned", "zombie_villager", "giant", "skeleton", "stray", "bogged", "wither_skeleton",
            "piglin", "piglin_brute", "zombified_piglin", "player",
        ]
        var cases: [(name: String, kind: String, fields: [String: NBT])] = kinds.map { (name: $0, kind: $0, fields: [:]) }
        cases.append(("fox_sleeping", "fox", ["Sleeping": .byte(1)]))
        cases.append(("fox_sleeping_baby", "fox", ["Sleeping": .byte(1), "Age": .int(-100)]))
        cases.append(("witch_holding", "witch", ["HandItems": .list(type: 10, [.compound(["id": .string("minecraft:potion"), "Count": .byte(1)])])]))
        cases.append(("bee_ground_calm", "bee", ["OnGround": .byte(1), "Motion": .list(type: 6, [.double(0), .double(0), .double(0)])]))
        cases.append(("bee_ground_moving", "bee", ["OnGround": .byte(1), "Motion": .list(type: 6, [.double(0.1), .double(0), .double(0)])]))
        cases.append(("bee_air_angry", "bee", ["OnGround": .byte(0), "AngerTime": .int(100)]))
        cases.append(("bee_ground_angry", "bee", ["OnGround": .byte(1), "AngerTime": .int(100)]))
        cases.append(
            (
                "bee_ground_moving_angry", "bee",
                ["OnGround": .byte(1), "Motion": .list(type: 6, [.double(0.1), .double(0), .double(0)]), "AngerTime": .int(100)]
            ))
        cases.append(("enderman_carrying", "enderman", ["carriedBlockState": .compound(["Name": .string("minecraft:stone")])]))
        for sitting in [false, true] {
            for baby in [false, true] {
                for pitch in [-25.0, 45.0] {
                    let saved: [String: NBT] = [
                        "LastPoseTick": .long(sitting ? -1234 : 1234), "Age": .int(baby ? -100 : 0),
                        "Rotation": .list(type: 5, [.float(0), .float(Float(pitch))]),
                    ]
                    cases.append(("camel_sitting_\(sitting)_baby_\(baby)_pitch_\(pitch)", "camel", saved))
                }
            }
        }
        for flags in 0..<8 {
            for baby in [false, true] {
                let saved: [String: NBT] = [
                    "Sitting": .byte(flags & 1 == 0 ? 0 : 1), "Sleeping": .byte(flags & 2 == 0 ? 0 : 1),
                    "Crouching": .byte(flags & 4 == 0 ? 0 : 1), "Age": .int(baby ? -100 : 0),
                ]
                cases.append(("fox_flags_\(flags)_baby_\(baby)", "fox", saved))
            }
        }
        for kind in humanoidKinds.sorted() {
            for left in [false, true] {
                let main: NBT = .compound(["id": .string("minecraft:iron_sword"), "count": .int(left ? 0 : 1), "Slot": .byte(0)])
                let off: NBT = .compound(["id": .string("minecraft:gold_ingot"), "count": .int(1), "Slot": .byte(-106)])
                var saved: [String: NBT] = ["LeftHanded": .byte(left ? 1 : 0), "Rotation": .list(type: 5, [.float(0), .float(25)])]
                if kind == "player" {
                    saved["Inventory"] = .list(type: 10, [main, off])
                    saved["SelectedItemSlot"] = .int(0)
                } else {
                    saved["HandItems"] = .list(type: 10, [main, off])
                }
                cases.append(("\(kind)_equipped_left_\(left)", kind, saved))
            }
        }
        var vehicles: [String: WorldEntity.Vehicle] = [:]
        for kind in humanoidKinds.union(["evoker", "vindicator", "pillager", "illusioner", "villager", "wandering_trader", "chicken"]).sorted() {
            let name = kind + "_passenger"
            cases.append((name, kind, ["Rotation": .list(type: 5, [.float(120), .float(30)])]))
            vehicles[name] = .init(id: "minecraft:horse", yaw: 0)
        }
        struct SavedLookCapture: Decodable { let profiles: [String: NativeSavedLookProfile] }
        let savedLook = try JSONDecoder().decode(
            SavedLookCapture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeSavedLook.json")))
        for state in [
            "horse_0", "camel_1", "armadillo_0", "armadillo_1", "fox_2", "fox_4", "bat_0", "bat_1", "cat_1", "parrot_1", "wolf_1", "shulker_1", "enderman_1",
            "armor_stand_1",
        ] {
            for baby in [false, true] {
                for inverted in [false, true] {
                    let profile = try XCTUnwrap(savedLook.profiles[state + "_baby_\(baby)_yaw_120_inverted_\(inverted)"])
                    let name = state + "_saved_look_baby_\(baby)_inverted_\(inverted)"
                    cases.append((name, profile.kind, profile.fields))
                    vehicles[name] = profile.entity.vehicle
                }
            }
        }
        struct SpecialRootCapture: Decodable { let profiles: [String: NativeSpecialRootProfile] }
        let specialRoots = try JSONDecoder().decode(
            SpecialRootCapture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeSpecialRoots.json")))
        for (key, profile) in specialRoots.profiles.sorted(by: { $0.key < $1.key }) where profile.gallery {
            let name = "special_root_" + key
            cases.append((name, profile.kind, profile.fields))
            vehicles[name] = profile.entity.vehicle
        }
        struct DeathRootCapture: Decodable { let profiles: [String: NativeDeathRootProfile] }
        let deathRoots = try JSONDecoder().decode(
            DeathRootCapture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeDeathRoots.json")))
        for (key, profile) in deathRoots.profiles.sorted(by: { $0.key < $1.key }) where profile.gallery {
            let name = "saved_death_" + key
            cases.append((name, profile.kind, profile.fields()))
            vehicles[name] = profile.entity().vehicle
        }
        struct NamedRootCapture: Decodable { let profiles: [String: NativeNamedRootProfile] }
        let namedRoots = try JSONDecoder().decode(
            NamedRootCapture.self, from: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeNamedSpecialRoots.json")))
        for (key, profile) in namedRoots.profiles.sorted(by: { $0.key < $1.key }) where profile.gallery {
            let name = "named_size_" + key
            cases.append((name, profile.kind, try profile.fields()))
            vehicles[name] = try profile.entity().vehicle
        }
        var gallery = [UInt8](repeating: 255, count: size * 3 * size * cases.count * 4)
        var measurements: [[String: Any]] = []
        var moving = 0
        for (row, value) in cases.enumerated() {
            let (name, kind, saved) = value
            let holding = saved["HandItems"] != nil
            var fields: [String: NBT] = [
                "id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Foreign": .long(42),
            ]
            fields.merge(saved) { _, value in value }
            let data = NBT.compound(fields)
            let entity = WorldEntity(
                id: "minecraft:" + kind, position: .zero, yaw: Float(data["Rotation"]?.items.first?.number ?? 0), data: data, vehicle: vehicles[name])
            let hasIdle = EntityAnimationClips.available(entity, models: objects).contains(.idle)
            let selection = try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials)
            XCTAssertEqual(selection.hasIdleAnimation, hasIdle, name)
            if hasIdle { moving += 1 }
            let model = try await renderer.prepareModel(selection)
            let humanoid = humanoidKinds.contains(kind)
            let orbit = ModelOrbit(azimuth: kind == "witch" || humanoid ? 215 : 35)
            let eye = orbit.eye(center: selection.center, radius: selection.radius * 1.25, aspect: 1, projectionTangent: CameraSnapshot.tangent)
            func image(_ time: Double, animated: Bool, model: RenderModel, entityTime: Double? = nil) async -> [UInt8] {
                let frame = ModelFrame(
                    texture: target, eye: eye, center: selection.center, aspect: 1, animatedTextures: false, animatedEntities: animated, time: time,
                    entityTime: entityTime)
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task { await renderer.drawModel(frame, model: model, onFailure: { XCTFail($0) }, completion: { done.resume() }) }
                }
                return pixels(target)
            }
            let secondTime: Double
            if kind == "fox", saved["Crouching"]?.integer == 1 {
                secondTime = 0.15
            } else if kind == "fox" || humanoid {
                secondTime = 5
            } else if kind == "witch" {
                secondTime = 3
            } else {
                secondTime = 0.7
            }
            let first = await image(0, animated: hasIdle, model: model)
            let second = await image(secondTime, animated: hasIdle, model: model)
            XCTAssertEqual(first != second, hasIdle, name)
            let paused = await image(secondTime, animated: hasIdle, model: model)
            XCTAssertEqual(second, paused, kind)
            let independent = await image(4, animated: hasIdle, model: model, entityTime: secondTime)
            XCTAssertEqual(second, independent, kind)
            let still = await image(4, animated: false, model: model)
            let later = await image(10, animated: false, model: model)
            XCTAssertEqual(still, later, kind)
            if kind == "squid" || kind == "glow_squid" {
                let resting = await image(1.8, animated: true, model: model)
                XCTAssertEqual(resting, still, kind)
            }
            func bake(_ vertices: [PreviewVertex]) -> [PreviewVertex] {
                vertices.map { vertex in
                    let reference = UInt32(vertex.texture.w)
                    let index = Int(RenderPreviewMotion(reference))
                    let point = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)
                    let changed =
                        index == 0 ? point : EntityMotion.sample(selection.motions[index - 1], at: secondTime, clip: hasIdle ? .idle : .still).point(point)
                    return PreviewVertex(
                        position: SIMD4(changed, vertex.position.w),
                        texture: SIMD4(
                            vertex.texture.x, vertex.texture.y, vertex.texture.z,
                            Float(RenderPackPreviewReference(RenderPreviewMetadata(reference), 0, RenderPreviewLightSample(reference)))),
                        color: vertex.color, shade: vertex.shade, ambient: vertex.ambient)
                }
            }
            let expected = SelectionModel(
                opaque: bake(selection.opaque), translucent: bake(selection.translucent), center: selection.center, radius: selection.radius,
                faces: selection.faces, overlays: bake(selection.overlays))
            let reference = try await renderer.prepareModel(expected)
            let cpu = await image(0, animated: false, model: reference)
            XCTAssertLessThan(zip(cpu, second).filter { abs(Int($0.0) - Int($0.1)) > 2 }.count, 200, kind)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let source = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: source, column: column, animate: true)
            if packet.motions.contains(where: { !$0.joints.isEmpty }) { XCTAssertNil(try TerrainPacketCodec.encode(packet)) }
            let terrain = try await renderer.prepareIsolation([packet])
            func scene(_ time: Double) async -> [UInt8] {
                let camera = CameraSnapshot(position: SIMD3<Double>(eye), forward: simd_normalize(selection.center - eye), aspect: 1, inputAt: nil)
                var frame = DrawableFrame(texture: target, camera: camera)
                frame.isolation = BlockSelection(.init(x: -10, y: -10, z: -10), .init(x: 10, y: 25, z: 10))
                frame.isolatedTerrain = terrain
                frame.view.animatedTextures = false
                frame.view.savedLighting = false
                frame.view.distanceFog = false
                frame.view.clouds = false
                frame.view.weather = false
                frame.animatedEntities = hasIdle
                frame.entityTime = time
                let submission = frame
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task {
                        await renderer.draw(submission) { _, error in
                            XCTAssertNil(error)
                            done.resume()
                        }
                    }
                }
                return pixels(target)
            }
            let sceneFirst = await scene(0)
            let sceneSecond = await scene(secondTime)
            XCTAssertEqual(sceneFirst != sceneSecond, hasIdle, "\(name): isolated frames")
            XCTAssertEqual(entity.data, data)
            if ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE"] == "1",
                ["piglin", "piglin_brute", "zombified_piglin", "witch", "cod", "zombie"].contains(kind)
            {
                var samples: [String: [Double]] = ["still_ms": [], "idle_ms": []]
                for index in 0..<36 {
                    for animated in index.isMultiple(of: 2) ? [false, true] : [true, false] {
                        let start = DispatchTime.now().uptimeNanoseconds
                        _ = await image(Double(index) / 20, animated: animated, model: model)
                        let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                        if index >= 4 { samples[animated ? "idle_ms" : "still_ms", default: []].append(milliseconds) }
                    }
                }
                var measurement: [String: Any] = ["kind": kind, "holding": holding, "samples": samples]
                if kind == "cod" || kind == "zombie" {
                    func singleSided(_ vertices: [PreviewVertex]) -> [PreviewVertex] {
                        vertices.map { vertex in
                            var position = vertex.position
                            position.w = Float(UInt32(position.w) & ~RenderSurfaceTwoSided | RenderSurfaceSingleSided)
                            return PreviewVertex(
                                position: position, texture: vertex.texture, color: vertex.color, shade: vertex.shade, ambient: vertex.ambient)
                        }
                    }
                    let before = SelectionModel(
                        opaque: singleSided(selection.opaque), translucent: singleSided(selection.translucent), center: selection.center,
                        radius: selection.radius, faces: selection.faces, overlays: singleSided(selection.overlays), motions: selection.motions)
                    let culled = try await renderer.prepareModel(before)
                    var cullingSamples: [String: [Double]] = ["native_no_cull_ms": [], "prior_single_sided_ms": []]
                    for index in 0..<36 {
                        let order =
                            index.isMultiple(of: 2)
                            ? [("native_no_cull_ms", model), ("prior_single_sided_ms", culled)]
                            : [("prior_single_sided_ms", culled), ("native_no_cull_ms", model)]
                        for (name, candidate) in order {
                            let start = DispatchTime.now().uptimeNanoseconds
                            _ = await image(Double(index) / 20, animated: true, model: candidate)
                            let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                            if index >= 4 { cullingSamples[name, default: []].append(milliseconds) }
                        }
                    }
                    measurement["culling_samples"] = cullingSamples
                }
                measurements.append(measurement)
            }
            for (col, pixels) in [first, second, still].enumerated() {
                for y in 0..<size {
                    let source = y * size * 4
                    let destination = ((row * size + y) * size * 3 + col * size) * 4
                    gallery.replaceSubrange(destination..<destination + size * 4, with: pixels[source..<source + size * 4])
                }
            }
        }
        XCTAssertEqual(cases.count, 296)
        XCTAssertEqual(moving, 137)
        print("STRUCTURA_IDLE_FRAME_CATALOG=\(cases.count),moving=\(moving),static=\(cases.count - moving),side=\(size)")
        if !measurements.isEmpty {
            let data = try JSONSerialization.data(withJSONObject: ["side": size, "samples": measurements], options: [.sortedKeys])
            if let output = ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] {
                let directory = URL(fileURLWithPath: output, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: directory.appendingPathComponent("native-idle-frames.json"), options: .atomic)
            }
            print("STRUCTURA_IDLE_FRAMES=" + String(decoding: data, as: UTF8.self))
        }
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"]
            ?? ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"]
        {
            var rgba = gallery
            for index in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(index, index + 2) }
            try FileManager.default.createDirectory(at: URL(fileURLWithPath: directory), withIntermediateDirectories: true)
            try ExportImages.png(rgba, width: size * 3, height: size * cases.count).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("entity-idle.png"))
        }
        await renderer.finish()
    }

    private func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }
}
