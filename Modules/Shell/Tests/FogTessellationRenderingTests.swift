import Assets
import Foundation
import Meshing
import Metal
import RenderStyle
import Rendering
import WorldModel
import XCTest

final class FogTessellationRenderingTests: XCTestCase {
    func testAcceptedBlendPreviewKeepsWorldFogUntilTheMeshArrives() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let texture = try target(device, width: 96, height: 96)
        let texel: [UInt8] = [255, 255, 255, 128]
        let texels = Array(repeating: texel, count: 256).flatMap { $0 }
        let materials = MaterialLibrary(textures: [.init(name: "translucent", rgba: texels)], layers: ["glass": 0])
        let address = ColumnAddress(x: 0, z: 0)
        let center = (48 * 96 + 48) * 4
        for fadesToBlack in [false, true] {
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            _ = await renderer.retain([address], revision: 1)
            let wall = try XCTUnwrap(packet(divided: false, mode: "terrain").opaque.first)
            let surface = wall.surface | BlockSurface.translucent.rawValue << RenderTerrainKindShift
            let quad = TerrainQuad(position: wall.position, surface: surface, tint: wall.tint, shape: wall.shape)
            var mesh = TerrainPacket(
                address: address, opaque: [], translucent: fadesToBlack ? [] : [quad], minimumY: 0, maximumY: 16,
                sourceFingerprint: 0, approximateStates: [])
            var face = try SurfaceMesh.unpack(quad, offset: .zero, models: [])
            if fadesToBlack {
                let object = ObjectQuad(
                    points: Array(face.points), uv: Array(face.uv), surface: .init(flags: face.material.flags | RenderSurfaceFadeFog)
                ).textured(0)
                mesh.objects = [object]
                face = SurfaceMesh.unpack(object, offset: .zero)
            }
            let model = try SelectionModel.build(SurfaceMesh(faces: [face], limitations: []), materials: materials)
            XCTAssertEqual(model.translucent.count, 6)
            let prepared = try await renderer.preparePreview(.init(vertices: model.translucent, origin: .zero, changedCells: 1))
            let preview = try XCTUnwrap(prepared)
            let frames = [false, true].map { parallel in
                frame(
                    texture,
                    camera: CameraSnapshot(position: .init(8, 8, -4), forward: .init(0, 0, 1), aspect: 1, inputAt: nil, orthographicSpan: parallel ? 16 : nil))
            }
            let fog = SIMD4<Float>(0.02, 0.05, 0.20, 0.16)
            var proposed: [UInt8] = []
            for var frame in frames {
                let dryBackground = try await pixels(frame, renderer: renderer)
                frame.preview = preview
                let dry = try await pixels(frame, renderer: renderer)
                frame.fog = fog
                let wet = try await pixels(frame, renderer: renderer)
                frame.preview = nil
                let wetBackground = try await pixels(frame, renderer: renderer)
                for offset in center..<center + 3 {
                    let backgroundDelta = linear(Double(wetBackground[offset]) / 255) - linear(Double(dryBackground[offset]) / 255)
                    let expected = linear(Double(dry[offset]) / 255) + backgroundDelta * (127.0 / 255)
                    XCTAssertEqual(Double(wet[offset]), encoded(expected) * 255, accuracy: 2)
                }
                proposed.append(wet[center + 2])
            }
            await renderer.invalidate([address], documentRevision: 1)
            await renderer.commitPreview(preview, revision: 1, addresses: [address])
            var accepted: [[UInt8]] = []
            for var frame in frames {
                frame.fog = fog
                accepted.append(try await self.pixels(frame, renderer: renderer))
            }
            _ = try await renderer.install([mesh], documentRevision: 1)
            for (index, var frame) in frames.enumerated() {
                frame.fog = fog
                let installed = try await self.pixels(frame, renderer: renderer)
                let largest = zip(accepted[index], installed).map { abs(Int($0) - Int($1)) }.max() ?? 0
                XCTAssertLessThanOrEqual(largest, 1, "FadeFog \(fadesToBlack), projection \(index)")
                XCTAssertGreaterThan(Int(proposed[index]), Int(installed[center + 2]) + 20)
            }
            await renderer.finish()
        }
    }

    func testMergedTerrainAndObjectsKeepTheSamePerPixelFogInBothProjections() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials(), openedAt: 0)
        let texture = try target(device, width: 96, height: 96)
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        var revision: UInt64 = 1
        do {
            for parallel in [false, true] {
                for mode in ["terrain", "object", "fade"] {
                    let camera = CameraSnapshot(
                        position: SIMD3(8, 8, -4), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil, orthographicSpan: parallel ? 16 : nil)
                    var images: [Bool: [UInt8]] = [:]
                    var dry: [UInt8] = []
                    for divided in [false, true] {
                        revision += 1
                        await renderer.invalidate([address], documentRevision: revision)
                        _ = try await renderer.install([packet(divided: divided, mode: mode)], documentRevision: revision)
                        var frame = frame(texture, camera: camera)
                        if !divided {
                            dry = try await pixels(frame, renderer: renderer)
                            XCTAssertGreaterThan(dry[(48 * 96 + 48) * 4 + 2], 200)
                        }
                        frame.fog = SIMD4(0.02, 0.05, 0.2, 1 / 60)
                        images[divided] = try await pixels(frame, renderer: renderer)
                    }
                    let merged = try XCTUnwrap(images[false])
                    let split = try XCTUnwrap(images[true])
                    let largest = zip(merged, split).map { abs(Int($0) - Int($1)) }.max() ?? 0
                    XCTAssertLessThanOrEqual(largest, 1, "\(parallel)/\(mode)")
                    let delta = Double(1) / 96
                    let half = parallel ? 8 : Double(CameraSnapshot.tangent) * 4
                    let distance = sqrt(16 + 2 * pow(delta * half, 2))
                    let amount = distance / 60
                    let center = (48 * 96 + 48) * 4
                    for (channel, fog) in [0.2, 0.05, 0.02].enumerated() {
                        let before = linear(Double(dry[center + channel]) / 255)
                        let expected = before * (1 - amount) + (mode == "fade" ? 0 : fog * amount)
                        XCTAssertEqual(Double(merged[center + channel]), encoded(expected) * 255, accuracy: 1.1, "\(parallel)/\(mode)")
                    }
                }
            }
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
    }

    func testFogGPUCostOnTheSameMergedWall() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials(), openedAt: 0)
        let texture = try target(device, width: 1024, height: 768)
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        _ = try await renderer.install(packet(divided: false, mode: "terrain"))
        let camera = CameraSnapshot(position: SIMD3(8, 8, -4), forward: SIMD3(0, 0, 1), aspect: 4 / 3, inputAt: nil)
        var dry: [Double] = []
        var wet: [Double] = []
        do {
            for i in 0..<24 {
                for enabled in i.isMultiple(of: 2) ? [false, true] : [true, false] {
                    var frame = frame(texture, camera: camera)
                    frame.fog = enabled ? SIMD4(0.02, 0.05, 0.2, 1 / 60) : .zero
                    let time = try await draw(frame, renderer: renderer)
                    if i >= 4 { if enabled { wet.append(time) } else { dry.append(time) } }
                }
            }
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
        let paired = zip(wet, dry).map { $0 - $1 }.sorted()
        let reportURL = URL(fileURLWithPath: "/tmp/structura-fragment-fog-gpu.json")
        var reports = ((try? Data(contentsOf: reportURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [[String: Any]]) ?? []
        reports.append([
            "pid": Int(ProcessInfo.processInfo.processIdentifier), "timestamp": Date().timeIntervalSince1970,
            "width": 1024, "height": 768, "pairs": 20, "off_ms": dry, "on_ms": wet,
            "off_median_ms": dry.sorted()[10], "on_median_ms": wet.sorted()[10], "paired_delta_median_ms": paired[10],
        ])
        let data = try JSONSerialization.data(withJSONObject: Array(reports.suffix(2)), options: [.sortedKeys])
        try data.write(to: reportURL, options: .atomic)
        print(
            "FOG_GPU 1024x768 one merged wall, 20 alternating pairs: off_median_ms=\(dry.sorted()[10]) on_median_ms=\(wet.sorted()[10]) paired_delta_median_ms=\(paired[10])"
        )
    }

    private func packet(divided: Bool, mode: String) -> TerrainPacket {
        let quads = (0..<16).flatMap { y in
            (0..<16).map { x in
                TerrainQuad(position: RenderPackPosition(UInt32(x), Int32(y), 0), surface: 4 << 16, tint: 0xffff_ffff, shape: 0)
            }
        }
        let merged = QuadMerge.merge(quads)
        XCTAssertEqual(merged.count, 1)
        let selected = divided ? quads : merged
        var packet = TerrainPacket(
            address: .init(x: 0, z: 0), opaque: mode == "terrain" ? selected : [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0,
            approximateStates: [])
        if mode != "terrain" {
            let surface = SurfaceMaterial(flags: mode == "fade" ? RenderSurfaceFadeFog : 0)
            let uv: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
            packet.objects = selected.map { quad in
                let x = Float(RenderPositionX(quad.position))
                let y = Float(RenderPositionY(quad.position))
                let w = divided ? 1 : Float(16)
                let h = divided ? 1 : Float(16)
                let points: [SIMD3<Float>] = [SIMD3(x + w, y, 0), SIMD3(x, y, 0), SIMD3(x, y + h, 0), SIMD3(x + w, y + h, 0)]
                return ObjectQuad(points: points, uv: uv, surface: surface).textured(0)
            }
        }
        return packet
    }

    private func materials() -> MaterialLibrary {
        MaterialLibrary(textures: [.init(name: "white", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
    }

    private func target(_ device: any MTLDevice, width: Int, height: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func frame(_ texture: any MTLTexture, camera: CameraSnapshot) -> DrawableFrame {
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.time = 0
        frame.view.animatedTextures = false
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        frame.view.distanceFog = false
        frame.view.savedLighting = false
        frame.view.faceShading = false
        frame.view.ambientOcclusion = false
        return frame
    }

    private func pixels(_ frame: DrawableFrame, renderer: MetalRenderer) async throws -> [UInt8] {
        _ = try await draw(frame, renderer: renderer)
        var values = [UInt8](repeating: 0, count: frame.texture.width * frame.texture.height * 4)
        frame.texture.getBytes(
            &values, bytesPerRow: frame.texture.width * 4, from: MTLRegionMake2D(0, 0, frame.texture.width, frame.texture.height), mipmapLevel: 0)
        return values
    }

    private func draw(_ frame: DrawableFrame, renderer: MetalRenderer) async throws -> Double {
        let result: (Double, String?) = await withCheckedContinuation { done in
            Task { await renderer.draw(frame) { time, error in done.resume(returning: (time, error)) } }
        }
        if let error = result.1 { throw WorldError.invalid(error) }
        return result.0
    }

    private func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
    private func encoded(_ value: Double) -> Double { value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055 }
}
