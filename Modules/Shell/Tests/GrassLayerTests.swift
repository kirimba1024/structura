import AppKit
import Assets
import Document
import MapsCore
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class GrassLayerTests: XCTestCase {
    func testCoplanarGrassLayerCoversItsBaseAtCloseObliqueAngles() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let red = TexturePixels(name: "red", rgba: Array(repeating: [UInt8(255), 0, 0, 255], count: 256).flatMap { $0 })
        let green = TexturePixels(name: "green", rgba: Array(repeating: [UInt8(0), 255, 0, 255], count: 256).flatMap { $0 })
        let materials = MaterialLibrary(textures: [red, green], layers: ["stone": 0, "grass": 1])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let point = BlockPosition(x: -59, y: 87, z: 897)
        let address = point.column
        let position = UInt32(point.x & 15) | UInt32(point.y + 2048) << 8 | UInt32(point.z & 15) << 24
        let base = TerrainQuad(position: position, surface: 4 << 16, tint: 0xffff_ffff, shape: 0)
        let overlay = TerrainQuad(position: position, surface: 1 | 4 << 16 | 1 << 19, tint: 0xffff_ffff, shape: 0)
        var packet = TerrainPacket(address: address, opaque: [base], translucent: [], minimumY: 87, maximumY: 88, sourceFingerprint: 0, approximateStates: [])
        packet.overlays = [overlay]
        _ = await renderer.retain([address], revision: 1)
        _ = try await renderer.install([packet], documentRevision: 0)
        var vertices: [PreviewVertex] = []
        for (quad, mode) in [(base, Float(2)), (overlay, Float(6))] {
            let face = try SurfaceMesh.unpack(
                quad, offset: SIMD3(Float(address.x * 16 - point.x), Float(-point.y), Float(address.z * 16 - point.z)), models: [])
            for i in [0, 1, 2, 0, 2, 3] {
                vertices.append(
                    PreviewVertex(
                        position: SIMD4(face.points[i], 1), texture: SIMD4(face.uv[i].x, face.uv[i].y, Float(face.texture), mode), color: face.color(at: i)))
            }
        }
        let preview = try await renderer.preparePreview(PreviewGeometry(vertices: vertices, origin: point, changedCells: 1, replacedBlocks: [point]))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 256, height: 256, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        for distance in [0.2, 0.5, 2.0, 8.0] {
            for sideways in [0.0, 0.13, 0.79, 2.35] {
                let target = point.vector + SIMD3(0.5, 0.5, 0)
                let eye = target + SIMD3(sideways, 0.23, -distance)
                let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(target - eye)), aspect: 1, inputAt: nil)
                let pixels = await render(DrawableFrame(texture: texture, camera: camera), renderer: renderer)
                let redPixels = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0 + 2] > 180 && pixels[$0 + 1] < 50 }.count
                XCTAssertEqual(redPixels, 0, "Grass layer exposed its base at distance \(distance), offset \(sideways)")
                XCTAssertGreaterThan(
                    stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0 + 1] > 180 && pixels[$0 + 2] < 50 }.count, 0,
                    "The terrain layer must actually be visible")
                let prepared = await render(DrawableFrame(texture: texture, camera: camera, preview: preview), renderer: renderer)
                let exposed = stride(from: 0, to: prepared.count, by: 4).filter { prepared[$0 + 2] > 180 && prepared[$0 + 1] < 50 }.count
                XCTAssertEqual(exposed, 0, "Preview layer exposed its base at distance \(distance), offset \(sideways)")
                XCTAssertGreaterThan(
                    stride(from: 0, to: prepared.count, by: 4).filter { prepared[$0 + 1] > 180 && prepared[$0 + 2] < 50 }.count, 0,
                    "The preview layer must actually be visible")
            }
        }
        await renderer.finish()
    }

    func testReportedGrassCoordinatesHaveOneLayerAndNoDraftDuplicate() async throws {
        let world = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/saves/A")
        guard FileManager.default.fileExists(atPath: world.path) else { throw XCTSkip("The reported world is unavailable") }
        let materials = try TestResources.materials()
        let reader = AnvilReader(world: world)
        let points = [BlockPosition(x: -59, y: 87, z: 897), BlockPosition(x: -56, y: 87, z: 898)]
        let address = points[0].column
        let source = try XCTUnwrap(reader.read(address))
        let view = DocumentView()
        let column = view.column(source)
        for point in points {
            let before = source.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15)
            let after = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15)
            print("REPORTED_GRASS \(point): disk \(before?.identifier ?? "air"), draft \(after?.identifier ?? "air")")
            let report = ["disk": before?.identifier ?? "air", "draft": after?.identifier ?? "air"]
            try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]).write(
                to: URL(fileURLWithPath: "/tmp/structura-grass-\(point.x)-\(point.y)-\(point.z).json"))
        }
        var neighbors: [ColumnAddress: ChunkColumn] = [:]
        for address in address.neighbors { if let column = try reader.read(address) { neighbors[address] = view.column(column) } }
        let packet = TerrainMesher.build(column, neighbors: neighbors, materials: materials, merge: false)
        let layers = packet.opaque + packet.overlays
        let keys = layers.map { SIMD4($0.position, $0.surface, $0.tint, $0.shape) }
        XCTAssertEqual(Set(keys).count, keys.count)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        var surrounding = neighbors
        surrounding[address] = column
        let packets = surrounding.values.map { column in
            TerrainMesher.build(
                column, neighbors: Dictionary(uniqueKeysWithValues: column.address.neighbors.compactMap { a in surrounding[a].map { (a, $0) } }),
                materials: materials)
        }
        _ = await renderer.retain(Set(surrounding.keys), revision: 1)
        _ = try await renderer.install(packets, documentRevision: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 640, height: 480, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let eye = SIMD3<Double>(-57.5, 88.3, 893)
        let target = SIMD3<Double>(-57.5, 87.4, 898)
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(target - eye)), aspect: 4 / 3, inputAt: nil)
        _ = await render(DrawableFrame(texture: texture, camera: camera), renderer: renderer)
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 480, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bitmapFormat: [], bytesPerRow: 640 * 4, bitsPerPixel: 32)!
        var pixels = [UInt8](repeating: 0, count: 640 * 480 * 4)
        texture.getBytes(&pixels, bytesPerRow: 640 * 4, from: MTLRegionMake2D(0, 0, 640, 480), mipmapLevel: 0)
        for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
        pixels.withUnsafeBytes {
            UnsafeMutableRawPointer(bitmap.bitmapData!).copyMemory(from: $0.baseAddress!.assumingMemoryBound(to: UInt8.self), byteCount: $0.count)
        }
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp/structura-reported-grass.png"))
        await renderer.finish()
    }

    func testGlassOnACutoutBoundaryDoesNotDarkenTheOpaqueTexels() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let leaves = TexturePixels(
            name: "leaves",
            rgba: (0..<256).flatMap { i -> [UInt8] in
                [255, 0, 0, (i % 16 / 4 + i / 16 / 4) % 2 == 0 ? 255 : 0]
            })
        let glass = TexturePixels(name: "glass", rgba: Array(repeating: [UInt8(0), 0, 255, 128], count: 256).flatMap { $0 })
        let materials = MaterialLibrary(textures: [leaves, glass], layers: ["leaves": 0, "glass": 1])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let faces: [(UInt32, Int)] = [(4, -1408), (4, -1404), (0, -1408), (1, -1408), (2, -1408), (3, -1408), (5, -1409)]
        for (index, boundary) in faces.enumerated() {
            let (face, z) = boundary
            let axis = Int(face / 2)
            var normal = SIMD3<Int>.zero
            normal[axis] = face.isMultiple(of: 2) ? -1 : 1
            let leafPoint = BlockPosition(x: face == 1 ? 175 : 160, y: 136, z: z)
            let glassPoint = leafPoint + normal
            func quad(_ p: BlockPosition, face: UInt32, material: UInt32) -> TerrainQuad {
                TerrainQuad(
                    position: UInt32(p.x & 15) | UInt32(p.y + 2048) << 8 | UInt32(p.z & 15) << 24,
                    surface: material | face << 16 | (material == 0 ? 1 : 2) << 19, tint: 0xffff_ffff, shape: 0)
            }
            let leaf = quad(leafPoint, face: face, material: 0)
            let pane = quad(glassPoint, face: face ^ 1, material: 1)
            let address = leafPoint.column
            let other = glassPoint.column
            _ = await renderer.retain([address, other], revision: UInt64(index + 1))
            for distance in face == 4 ? [0.2, 0.5, 2.0, 8.0] : [0.2] {
                for sideways in face == 4 ? [0.0, 0.13, 0.79, 2.35] : [0.13] {
                    let target = leafPoint.vector + 0.5 + SIMD3<Double>(normal) * 0.5
                    var eye = target + SIMD3<Double>(normal) * distance
                    eye[(axis + 1) % 3] += sideways
                    eye[(axis + 2) % 3] += 0.23
                    let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(target - eye)), aspect: 1, inputAt: nil)
                    func packet(_ a: ColumnAddress, _ opaque: [TerrainQuad], _ translucent: [TerrainQuad]) -> TerrainPacket {
                        TerrainPacket(
                            address: a, opaque: opaque, translucent: translucent, minimumY: min(leafPoint.y, glassPoint.y),
                            maximumY: max(leafPoint.y, glassPoint.y) + 1, sourceFingerprint: 0, approximateStates: [])
                    }
                    _ = try await renderer.install(
                        address == other ? [packet(address, [leaf], [])] : [packet(address, [leaf], []), packet(other, [], [])], documentRevision: 0)
                    let before = await render(DrawableFrame(texture: texture, camera: camera), renderer: renderer)
                    _ = try await renderer.install(
                        address == other ? [packet(address, [leaf], [pane])] : [packet(address, [leaf], []), packet(other, [], [pane])], documentRevision: 0)
                    let after = await render(DrawableFrame(texture: texture, camera: camera), renderer: renderer)
                    let solid = stride(from: 0, to: before.count, by: 4).filter { before[$0 + 2] > 180 && before[$0 + 1] < 50 && before[$0] < 50 }
                    XCTAssertGreaterThan(solid.count, 0)
                    let changed = solid.filter { abs(Int(after[$0 + 2]) - Int(before[$0 + 2])) > 3 || abs(Int(after[$0]) - Int(before[$0])) > 3 }.count
                    XCTAssertEqual(changed, 0, "Glass/leaf boundary face=\(face), z=\(z), distance=\(distance), sideways=\(sideways)")
                    let holes = stride(from: 0, to: before.count, by: 4).filter { before[$0 + 1] > 100 && before[$0 + 2] > 100 }
                    if !holes.isEmpty {
                        XCTAssertGreaterThan(
                            holes.filter { Int(after[$0]) > Int(after[$0 + 2]) + 20 }.count, 0,
                            "Glass remains visible through cutout holes: z=\(z), distance=\(distance), sideways=\(sideways)")
                    }
                    if distance >= 2, sideways == 0 {
                        let front = quad(glassPoint, face: face, material: 1)
                        _ = try await renderer.install(
                            address == other ? [packet(address, [leaf], [front])] : [packet(address, [leaf], []), packet(other, [], [front])],
                            documentRevision: 0)
                        let foreground = await render(DrawableFrame(texture: texture, camera: camera), renderer: renderer)
                        XCTAssertGreaterThan(
                            solid.filter { Int(foreground[$0]) > Int(before[$0]) + 20 && Int(foreground[$0 + 2]) + 20 < Int(before[$0 + 2]) }.count, 0,
                            "Glass in front of the leaf remains visible")
                    }
                    if z == -1408, distance == 0.2, sideways == 0, let directory = ProcessInfo.processInfo.environment["STRUCTURA_GLASS_REVIEW"] {
                        try Data(before).write(to: URL(fileURLWithPath: directory).appendingPathComponent("leaves.bgra"))
                        try Data(after).write(to: URL(fileURLWithPath: directory).appendingPathComponent("glass-leaves.bgra"))
                    }
                }
            }
        }
        await renderer.finish()
    }

    private func render(_ frame: DrawableFrame, renderer: MetalRenderer) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        let texture = frame.texture
        var result = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&result, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return result
    }
}
