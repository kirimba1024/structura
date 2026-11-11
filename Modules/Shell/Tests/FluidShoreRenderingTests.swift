import Analysis
import Assets
import Meshing
import Metal
import RenderStyle
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

final class FluidShoreRenderingTests: XCTestCase {
    private let width = 256, height = 192

    func testSourceFlowAndFallingFluidMatchClosedShoreSurfacesOffscreen() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        for kind in ["water", "lava"] {
            let materials = materials(kind)
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            var revision: UInt64 = 0
            for level in [0, 5, 8] {
                for shore in 0..<3 {
                    for origin in [BlockPosition.zero, .init(x: 14, y: 14, z: 14)] {
                        let value = fixture(kind, level: level, shore: shore)
                        let columns = try ClipboardColumns.build(value, at: origin)
                        let actual = columns.keys.sorted().map { TerrainMesher.build(columns[$0]!, neighbors: columns, materials: materials, merge: false) }
                        let covered = Set([1, 2].map { origin + SIMD3($0, 1, 1) })
                        let fluid = value.palette[1]
                        let material = materials.material(fluid)
                        let packedHeight = UInt32((Float(8 - (level >= 8 ? 0 : level)) / 9 * 127).rounded())
                        let shape = UInt32(RenderFluidShape) | (0..<4).reduce(UInt32(0)) { $0 | packedHeight << ($1 * 7) }
                        func isCovered(_ quad: TerrainQuad, address: ColumnAddress) -> Bool {
                            quad.surface >> 16 & 7 == 3
                                && covered.contains(
                                    BlockPosition(
                                        x: address.x * 16 + Int(quad.position & 255),
                                        y: Int(quad.position >> 8 & 65535) - 2048, z: address.z * 16 + Int(quad.position >> 24)))
                        }
                        func packets(closed: Bool) -> [TerrainPacket] {
                            actual.map { packet in
                                var opaque = packet.opaque.filter { !isCovered($0, address: packet.address) }
                                var translucent = packet.translucent.filter { !isCovered($0, address: packet.address) }
                                if closed {
                                    for point in covered.filter({ $0.column == packet.address }).sorted(by: { $0.x < $1.x }) {
                                        let top = TerrainQuad(
                                            position: RenderPackPosition(UInt32(point.x & 15), Int32(point.y), UInt32(point.z & 15)),
                                            surface: UInt32(material.faces[3]) | 3 << 16 | (kind == "water" ? 2 << 19 : 0), tint: material.tint, shape: shape)
                                        if kind == "water" { translucent.append(top) } else { opaque.append(top) }
                                    }
                                }
                                return TerrainPacket(
                                    address: packet.address, opaque: opaque, translucent: translucent, minimumY: packet.minimumY,
                                    maximumY: packet.maximumY, sourceFingerprint: packet.sourceFingerprint, approximateStates: packet.approximateStates)
                            }
                        }
                        let fluidY = Float(1) + Float(packedHeight) / 127
                        let offset = SIMD3<Double>(Double(origin.x), Double(origin.y), Double(origin.z))
                        let eyes = [SIMD3<Double>(2, Double(fluidY) + 0.18, 5.5), SIMD3<Double>(5, 5, 7)]
                        let cameras = eyes.map { eye in
                            CameraSnapshot(
                                position: eye + offset,
                                forward: simd_normalize(SIMD3<Float>(SIMD3<Double>(2, Double(fluidY), 1.5) - eye)), aspect: 4 / 3, inputAt: nil)
                        }
                        func install(_ packets: [TerrainPacket]) async throws {
                            revision += 1
                            _ = await renderer.retain(Set(columns.keys), revision: revision)
                            _ = try await renderer.install(packets, documentRevision: revision)
                        }
                        func render(_ camera: CameraSnapshot) async throws -> [UInt8] {
                            var frame = DrawableFrame(texture: texture, camera: camera)
                            frame.view.faceShading = false
                            frame.view.ambientOcclusion = false
                            frame.view.animatedTextures = false
                            frame.view.distanceFog = false
                            frame.time = 0
                            let ready = frame
                            let error: String? = await withCheckedContinuation { done in
                                Task { await renderer.draw(ready) { _, error in done.resume(returning: error) } }
                            }
                            if let error { throw WorldError.invalid(error) }
                            var bytes = [UInt8](repeating: 0, count: width * height * 4)
                            texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
                            return bytes
                        }
                        try await install(actual)
                        var images: [[UInt8]] = []
                        for camera in cameras { images.append(try await render(camera)) }
                        try await install(packets(closed: true))
                        for (index, camera) in cameras.enumerated() {
                            let reference = try await render(camera)
                            XCTAssertEqual(images[index], reference, "\(kind), level \(level), shore \(shore), origin \(origin), view \(index)")
                            try snapshot(images[index], name: "\(kind)-level\(level)-shore\(shore)-x\(origin.x)-view\(index)")
                        }
                        try await install(packets(closed: false))
                        let hole = try await render(cameras[0])
                        XCTAssertNotEqual(images[0], hole, "The low view must expose a missing surface: \(kind), level \(level), shore \(shore)")
                    }
                }
            }
            await renderer.finish()
        }
    }

    private func materials(_ kind: String) -> MaterialLibrary {
        func texture(_ name: String, _ color: [UInt8]) -> TexturePixels {
            TexturePixels(name: name, rgba: Array(repeating: color, count: 256).flatMap { $0 })
        }
        return MaterialLibrary(
            textures: [
                texture(kind, kind == "water" ? [40, 90, 220, 255] : [245, 130, 35, 255]),
                texture("gravel", [180, 180, 180, 255]), texture("netherrack", [160, 15, 25, 255]),
            ],
            layers: ["water_still": 0, "water_flow": 0, "lava_still": 0, "lava_flow": 0, "gravel": 1, "netherrack": 2])
    }

    private func fixture(_ kind: String, level: Int, shore: Int) -> BlockClipboard {
        var indices = [UInt32](repeating: 0, count: 80)
        for z in 0..<5 {
            for x in 0..<4 {
                indices[x + z * 4] = 2
                if z == 0 { for y in 1...3 { indices[x + z * 4 + y * 20] = 3 } } else if z < 4 { indices[x + z * 4 + 20] = 1 }
            }
        }
        for x in 1...2 { indices[x + 4 + 2 * 20] = 2 }
        if shore == 1 {
            for z in 1..<4 { for y in 1...2 { indices[3 + z * 4 + y * 20] = 2 } }
        } else if shore == 2 {
            for z in 1...2 { for y in 1...(4 - z) { indices[3 + z * 4 + y * 20] = 2 } }
        }
        return BlockClipboard(
            dataVersion: 3955, size: SIMD3(4, 4, 5),
            palette: [
                .air,
                .init(name: "minecraft:" + kind, properties: ["level": String(level)]),
                .init(name: "minecraft:gravel", properties: [:]), .init(name: "minecraft:netherrack", properties: [:]),
            ], indices: indices, objects: [])
    }

    private func snapshot(_ pixels: [UInt8], name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        var rgba = pixels
        for index in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(index, index + 2) }
        try ExportImages.png(rgba, width: width, height: height).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
