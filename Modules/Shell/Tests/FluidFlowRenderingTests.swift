import Assets
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

final class FluidFlowRenderingTests: XCTestCase {
    func testDistinctStillAndFlowTexturesMatchNativeUVInTerrainPreviewAcceptedAndModels() async throws {
        let materials = try FluidFlowFixture.materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let actual = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let point = BlockPosition(x: 8, y: 8, z: 8)
        var revision: UInt64 = 2
        var directions: [String: [UInt8]] = [:]
        do {
            for row in try FluidFlowFixture.load().rows where ["still_0", "still_5", "still_8", "east", "west", "north", "south"].contains(row.name) {
                let columns = row.columns(at: point)
                let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials, merge: false)
                for side in row.name == "still_8" ? [3, 0, 1, 4, 5] : [3] {
                    let quad = try XCTUnwrap(
                        (packet.opaque + packet.translucent).first { q in
                            q.position == RenderPackPosition(8, 8, 8) && q.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask == UInt32(side)
                        })
                    let face = try SurfaceMesh.unpack(quad, offset: .zero, models: [])
                    let uv = face.points.map { position -> SIMD2<Float> in
                        let p = position - SIMD3<Float>(point.vector)
                        if side != 3 {
                            let u = side == 0 ? p.z : side == 1 ? 1 - p.z : side == 4 ? 1 - p.x : p.x
                            return SIMD2(u * 0.5, (1 - p.y) * 0.5)
                        }
                        if row.flow.allSatisfy({ $0 == 0 }) { return SIMD2(p.x, p.z) }
                        let angle = atan2(row.flow[1], row.flow[0]) - Double.pi / 2
                        let c = Float(cos(angle)) * 0.5
                        let s = Float(sin(angle)) * 0.5
                        return SIMD2(0.5 + (p.x - 0.5) * c + (p.z - 0.5) * s, 0.5 + (p.z - 0.5) * c - (p.x - 0.5) * s)
                    }
                    let expected = SurfaceFace(
                        points: Array(face.points), uv: uv, texture: face.texture, color: face.baseColor, material: face.material, shade: face.shade)
                    let direction: SIMD3<Float> =
                        side == 3 ? SIMD3(0, 1, 0.001) : side == 0 ? SIMD3(-1, 0, 0) : side == 1 ? SIMD3(1, 0, 0) : side == 4 ? SIMD3(0, 0, -1) : SIMD3(0, 0, 1)
                    let focus = SIMD3<Float>(point.vector) + SIMD3(repeating: 0.5)
                    let camera = CameraSnapshot(
                        position: SIMD3<Double>(focus + direction * 3), forward: -simd_normalize(direction), aspect: 1, inputAt: nil, orthographicSpan: 1.5)
                    for path in ["terrain", "preview", "accepted", "model"] {
                        let shown = try await image(
                            actual, texture: texture, camera: camera, quad: quad, face: face, materials: materials, path: path, revision: revision)
                        let wanted = try await image(
                            reference, texture: texture, camera: camera, quad: nil, face: expected, materials: materials, path: path, revision: revision)
                        XCTAssertTrue(shown == wanted, "\(row.kind)/\(row.name)/\(side)/\(path)")
                        if side == 3 {
                            directions[row.kind + row.name + path] = shown
                        }
                        revision += 2
                    }
                }
            }
            for kind in ["water", "lava"] {
                for path in ["terrain", "preview", "accepted", "model"] {
                    XCTAssertTrue(directions[kind + "east" + path] != directions[kind + "west" + path])
                    XCTAssertTrue(directions[kind + "north" + path] != directions[kind + "south" + path])
                    XCTAssertTrue(directions[kind + "east" + path] != directions[kind + "still_0" + path])
                }
            }
        } catch {
            await actual.finish()
            await reference.finish()
            throw error
        }
        await actual.finish()
        await reference.finish()
    }

    private func image(
        _ renderer: MetalRenderer, texture: any MTLTexture, camera: CameraSnapshot, quad: TerrainQuad?, face: SurfaceFace,
        materials: MaterialLibrary, path: String, revision: UInt64
    ) async throws -> [UInt8] {
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        await renderer.invalidate([address], documentRevision: revision - 1)
        var packet = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 8, maximumY: 9, sourceFingerprint: 0, approximateStates: [])
        if path == "terrain" {
            if let quad {
                packet = TerrainPacket(
                    address: address, opaque: face.material.alpha == .blend ? [] : [quad], translucent: face.material.alpha == .blend ? [quad] : [],
                    minimumY: 8, maximumY: 9, sourceFingerprint: 0, approximateStates: [])
            } else {
                let tint = quadTint(face.baseColor)
                packet.objects = [ObjectQuad(points: Array(face.points), uv: Array(face.uv), tint: tint, surface: face.material).textured(UInt16(face.texture))]
            }
        }
        _ = try await renderer.install([packet], documentRevision: revision - 1)
        let model = try SelectionModel.build(SurfaceMesh(faces: [face], limitations: []), materials: materials)
        if path == "model" {
            let ready = try await renderer.prepareModel(model)
            let focus = SIMD3<Float>(8.5, 8.5, 8.5)
            let frame = ModelFrame(
                texture: texture, eye: SIMD3<Float>(camera.position), center: focus, aspect: 1, animatedTextures: false, animatedEntities: false, time: 0)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, onFailure: { XCTFail($0) }) { done.resume() } }
            }
        } else {
            var frame = DrawableFrame(texture: texture, camera: camera)
            frame.time = 0
            frame.view.animatedTextures = false
            frame.view.clouds = false
            frame.view.weatherMode = .clear
            frame.view.distanceFog = false
            frame.view.savedLighting = false
            frame.view.faceShading = false
            if path == "preview" || path == "accepted" {
                let geometry = PreviewGeometry(vertices: model.opaque + model.overlays + model.translucent, origin: .zero, changedCells: 1)
                let ready = try await renderer.preparePreview(geometry)
                let prepared = try XCTUnwrap(ready)
                if path == "preview" { frame.preview = prepared } else { await renderer.commitPreview(prepared, revision: revision, addresses: [address]) }
            }
            let submission = frame
            let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                Task { await renderer.draw(submission) { _, error in done.resume(returning: error) } }
            }
            if let error { throw WorldError.invalid(error) }
        }
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return pixels
    }

    private func quadTint(_ color: SIMD4<Float>) -> UInt32 {
        UInt32((color.x * 255).rounded()) | UInt32((color.y * 255).rounded()) << 8 | UInt32((color.z * 255).rounded()) << 16 | 0xff00_0000
    }
}
