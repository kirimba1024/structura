import Analysis
import Assets
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

final class NativeClipRenderingTests: XCTestCase {
    func testNativeClipsUseSharedCPUMatricesAndPauseAndStillKeepTheirFrames() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let size = 128
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        for (kind, clip, time) in [
            ("armadillo", "roll_up", 0.35), ("bat", "flying", 0.23), ("breeze", "jump", 0.4), ("camel", "standup", 1.3),
            ("frog", "croak", 0.58), ("sniffer", "dig", 3.0), ("warden", "roar", 1.0),
            ("item", "idle", 0.7), ("end_crystal", "idle", 1.85),
            ("cow", "death", 0.5), ("pufferfish", "death", 0.5), ("phantom", "death", 0.5), ("shulker", "death", 0.5), ("horse", "death", 0.5),
        ] {
            var fields = NBTCompound([
                "id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "UUID": .ints([1, 2, 3, 4]),
            ])
            if kind == "item" { fields["Item"] = .compound(["id": .string("minecraft:diamond"), "count": .int(1)]) }
            if clip == "death" {
                fields["Rotation"] = .list(type: 5, [.float(137), .float(30)])
                if ["cow", "shulker", "horse"].contains(kind) { fields["CustomName"] = .string("Dinnerbone") }
                if kind == "pufferfish" { fields["PuffState"] = .int(2) }
                if kind == "shulker" {
                    fields["AttachFace"] = .byte(4)
                    fields["Peek"] = .byte(65)
                }
            }
            let data = NBT.compound(fields)
            let entity = WorldEntity(
                id: "minecraft:" + kind, position: .zero, yaw: Float(data["Rotation"]?.items.first?.number ?? 0), data: data,
                vehicle: kind == "shulker" ? .init(id: "minecraft:horse", yaw: 25) : nil)
            let selection = try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials)
            let model = try await renderer.prepareModel(selection)
            let orbit = kind == "frog" ? ModelOrbit(azimuth: 145, elevation: -10) : ModelOrbit()
            let eye = orbit.eye(center: selection.center, radius: selection.radius * 1.4, aspect: 1, projectionTangent: CameraSnapshot.tangent)
            func image(_ model: RenderModel, seconds: Double, enabled: Bool, selected: EntityAnimationID) async -> [UInt8] {
                let frame = ModelFrame(
                    texture: target, eye: eye, center: selection.center, aspect: 1, animatedTextures: false,
                    animatedEntities: enabled, entityTime: seconds, entityClip: selected, entityClipTime: seconds)
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task { await renderer.drawModel(frame, model: model, onFailure: { XCTFail($0) }, completion: { done.resume() }) }
                }
                var bytes = [UInt8](repeating: 0, count: size * size * 4)
                target.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
                return bytes
            }
            let id = EntityAnimationID(rawValue: clip)
            let first = await image(model, seconds: 0, enabled: true, selected: id)
            let second = await image(model, seconds: time, enabled: true, selected: id)
            XCTAssertTrue(first != second, kind)
            let paused = await image(model, seconds: time, enabled: true, selected: id)
            XCTAssertTrue(second == paused, kind)
            let still = await image(model, seconds: 0, enabled: false, selected: id)
            let later = await image(model, seconds: 100, enabled: false, selected: id)
            XCTAssertTrue(still == later, kind)
            func bake(_ vertices: [PreviewVertex]) -> [PreviewVertex] {
                vertices.map { vertex in
                    let reference = UInt32(vertex.texture.w)
                    let index = Int(RenderPreviewMotion(reference))
                    let point = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)
                    let changed = index == 0 ? point : EntityMotion.sample(selection.motions[index - 1], at: time, clip: id, clipTime: time).point(point)
                    return PreviewVertex(
                        position: SIMD4(changed, vertex.position.w),
                        texture: SIMD4(
                            vertex.texture.x, vertex.texture.y, vertex.texture.z,
                            Float(RenderPackPreviewReference(RenderPreviewMetadata(reference), 0, RenderPreviewLightSample(reference)))),
                        color: vertex.color, shade: vertex.shade, ambient: vertex.ambient)
                }
            }
            let baked = SelectionModel(
                opaque: bake(selection.opaque), translucent: bake(selection.translucent), center: selection.center, radius: selection.radius,
                faces: selection.faces, overlays: bake(selection.overlays))
            let reference = try await renderer.prepareModel(baked)
            let cpu = await image(reference, seconds: 0, enabled: false, selected: .still)
            XCTAssertLessThan(zip(cpu, second).filter { abs(Int($0.0) - Int($0.1)) > 2 }.count, 200, kind)
            XCTAssertEqual(entity.data, data)
        }
        await renderer.finish()
    }
}
