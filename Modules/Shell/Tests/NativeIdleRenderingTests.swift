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
        let kinds = ["blaze", "ghast", "salmon", "fox", "squid", "glow_squid", "piglin", "piglin_brute", "zombified_piglin", "witch"]
        let cases = kinds.map { (kind: $0, holding: false) } + [(kind: "witch", holding: true)]
        var gallery = [UInt8](repeating: 255, count: size * 3 * size * cases.count * 4)
        var measurements: [[String: Any]] = []
        for (row, value) in cases.enumerated() {
            let (kind, holding) = value
            var fields: [String: NBT] = [
                "id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Foreign": .long(42),
            ]
            if kind == "fox" { fields["Sleeping"] = .byte(1) }
            if holding { fields["HandItems"] = .list(type: 10, [.compound(["id": .string("minecraft:potion"), "Count": .byte(1)])]) }
            let data = NBT.compound(fields)
            let entity = WorldEntity(id: "minecraft:" + kind, position: .zero, yaw: 0, data: data)
            let selection = try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials)
            XCTAssertFalse(selection.motions.isEmpty, kind)
            let model = try await renderer.prepareModel(selection)
            let orbit = ModelOrbit(azimuth: kind == "witch" ? 215 : 35)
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
            let secondTime = kind == "fox" ? 5.0 : kind == "witch" ? 3.0 : 0.7
            let first = await image(0, animated: true, model: model)
            let second = await image(secondTime, animated: true, model: model)
            XCTAssertTrue(first != second, "\(kind), holding \(holding): idle frames must differ")
            let paused = await image(secondTime, animated: true, model: model)
            XCTAssertEqual(second, paused, kind)
            let independent = await image(4, animated: true, model: model, entityTime: secondTime)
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
                    let changed = index == 0 ? point : EntityMotion.sample(selection.motions[index - 1], at: secondTime).point(point)
                    return PreviewVertex(
                        position: SIMD4(changed, vertex.position.w),
                        texture: SIMD4(
                            vertex.texture.x, vertex.texture.y, vertex.texture.z,
                            Float(RenderPackPreviewReference(RenderPreviewMetadata(reference), 0, RenderPreviewLightSample(reference)))), color: vertex.color)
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
            XCTAssertNil(try TerrainPacketCodec.encode(packet))
            let terrain = try await renderer.prepareIsolation([packet])
            func scene(_ time: Double) async -> [UInt8] {
                let camera = CameraSnapshot(position: SIMD3<Double>(eye), forward: simd_normalize(selection.center - eye), aspect: 1, inputAt: nil)
                var frame = DrawableFrame(texture: target, camera: camera)
                frame.isolation = BlockSelection(.init(x: -10, y: -10, z: -10), .init(x: 10, y: 25, z: 10))
                frame.isolatedTerrain = terrain
                frame.view.animatedTextures = false
                frame.view.savedLighting = false
                frame.view.distanceFog = false
                frame.animatedEntities = true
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
            XCTAssertTrue(sceneFirst != sceneSecond, "\(kind), holding \(holding): isolated frames must differ")
            XCTAssertEqual(entity.data, data)
            if ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE"] == "1",
                ["piglin", "piglin_brute", "zombified_piglin", "witch"].contains(kind)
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
                measurements.append(["kind": kind, "holding": holding, "samples": samples])
            }
            for (col, pixels) in [first, second, still].enumerated() {
                for y in 0..<size {
                    let source = y * size * 4
                    let destination = ((row * size + y) * size * 3 + col * size) * 4
                    gallery.replaceSubrange(destination..<destination + size * 4, with: pixels[source..<source + size * 4])
                }
            }
        }
        if !measurements.isEmpty {
            let data = try JSONSerialization.data(withJSONObject: ["side": size, "samples": measurements], options: [.sortedKeys])
            if let output = ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] {
                let directory = URL(fileURLWithPath: output, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: directory.appendingPathComponent("humanoid-idle-frames.json"), options: .atomic)
            }
            print("STRUCTURA_HUMANOID_IDLE_FRAMES=" + String(decoding: data, as: UTF8.self))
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
