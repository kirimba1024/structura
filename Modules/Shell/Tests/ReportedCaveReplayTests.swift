import AppKit
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@MainActor final class ReportedCaveReplayTests: XCTestCase {
    func testReadOnlyReportedCaveCoordinatesInEditorAndSavedLighting() async throws {
        guard let output = ProcessInfo.processInfo.environment["STRUCTURA_SCENE_REVIEW"] else { throw XCTSkip("Opt-in read-only replay of the reported world") }
        let directory = URL(fileURLWithPath: output)
        let world = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/saves/A")
        guard FileManager.default.fileExists(atPath: world.path) else { throw XCTSkip("Reported world A is unavailable") }
        let materials = try await Task.detached { try TestResources.materials() }.value
        let packets = try await Task.detached {
            let reader = AnvilReader(world: world)
            var columns: [ColumnAddress: ChunkColumn] = [:]
            for z in -98 ... -84 {
                for x in 1...17 {
                    let address = ColumnAddress(x: x, z: z)
                    if let column = try reader.read(address) { columns[address] = column }
                }
            }
            return columns.values.map { column in
                TerrainMesher.build(
                    column, neighbors: Dictionary(uniqueKeysWithValues: column.address.neighbors.compactMap { a in columns[a].map { (a, $0) } }),
                    materials: materials)
            }
        }.value
        XCTAssertGreaterThan(packets.count, 100)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await renderer.retain(Set(packets.map(\.address)), revision: 1)
        _ = try await renderer.install(packets, documentRevision: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 800, height: 600, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let views: [(SIMD3<Double>, Double, Double)] = [
            (SIMD3(150.1001349, 53.4307917, -1452.5056011), -22.2, 76.1), (SIMD3(127.7, 44.5, -1456.9), -24.9, -12.1),
        ]
        var reports: [[String: Any]] = []
        for (index, view) in views.enumerated() {
            for mode in 0..<3 {
                let yaw = view.1 * .pi / 180
                let pitch = view.2 * .pi / 180
                let forward = SIMD3<Float>(Float(-sin(yaw) * cos(pitch)), Float(-sin(pitch)), Float(cos(yaw) * cos(pitch)))
                let camera = CameraSnapshot(position: view.0, forward: forward, aspect: 4 / 3, inputAt: nil)
                var frame = DrawableFrame(texture: texture, camera: camera)
                frame.dimensionID = "minecraft:overworld"
                frame.view.clouds = false
                frame.view.distanceFog = false
                frame.view.savedLighting = mode == 2
                if mode != 0 {
                    frame.view.dayTime = 10622
                    frame.view.brightness = 0.31
                }
                let started = Date.timeIntervalSinceReferenceDate
                let error: String? = await withCheckedContinuation { done in Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } } }
                XCTAssertNil(error)
                var pixels = [UInt8](repeating: 0, count: 800 * 600 * 4)
                texture.getBytes(&pixels, bytesPerRow: 800 * 4, from: MTLRegionMake2D(0, 0, 800, 600), mipmapLevel: 0)
                let black = stride(from: 0, to: pixels.count, by: 4).filter { max(pixels[$0], pixels[$0 + 1], pixels[$0 + 2]) < 10 }.count
                let name = "cave-\(index)-\(["editor","world-working-light","world-saved-light"][mode])"
                reports.append(["name": name, "black_pixels": black, "render_and_readback_ms": (Date.timeIntervalSinceReferenceDate - started) * 1000])
                let bitmap = try XCTUnwrap(
                    NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 600, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                        colorSpaceName: .deviceRGB, bitmapFormat: [], bytesPerRow: 800 * 4, bitsPerPixel: 32))
                for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
                pixels.withUnsafeBytes { UnsafeMutableRawPointer(bitmap.bitmapData!).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
            }
        }
        let report: [String: Any] = [
            "scope": "read-only source columns; offscreen geometry, no input or window scheduling", "columns": packets.count,
            "opaque_quads": packets.reduce(0) { $0 + $1.opaque.count }, "translucent_quads": packets.reduce(0) { $0 + $1.translucent.count }, "frames": reports,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]).write(
            to: directory.appendingPathComponent("cave-replay.json"))
        await renderer.finish()
    }
}
