import Analysis
import Assets
import CryptoKit
import Foundation
import Meshing
import Metal
import Rendering
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class ReportedWorldRenderingTests: XCTestCase {
    func testReadOnlyFlightSkyWhileReportedWorldColumnsArrive() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_REPORTED_WORLD_REPLAY"] else {
            throw XCTSkip("Explicit read-only replay of the reported world")
        }
        let world = URL(fileURLWithPath: path)
        let prepared = try await Task.detached {
            let materials = try MaterialLibrary.load(from: MinecraftClient.jar("26.3"))
            let reader = AnvilReader(world: world)
            let files = ["r.-1.0.mca", "r.-1.1.mca"].map { world.appendingPathComponent("region/" + $0) }
            let hashes = try files.map { SHA256.hash(data: try Data(contentsOf: $0, options: .mappedIfSafe)).description }
            var columns: [ColumnAddress: ChunkColumn] = [:]
            for z in 26...35 {
                for x in -18 ... -11 {
                    let address = ColumnAddress(x: x, z: z)
                    guard let column = try reader.read(address) else { throw WorldError.invalid("Reported replay column is unavailable: \(address)") }
                    columns[address] = column
                }
            }
            let packets = columns.keys.sorted().filter { (-17 ... -12).contains($0.x) && (27...34).contains($0.z) }.map {
                TerrainMesher.build(columns[$0]!, neighbors: columns, materials: materials)
            }.sorted {
                if $0.translucent.count != $1.translucent.count { return $0.translucent.count > $1.translucent.count }
                return $0.address < $1.address
            }
            return (materials, packets, files, hashes, Set(columns.values.map(\.dataVersion)).sorted())
        }.value
        let packets = prepared.1
        XCTAssertEqual(packets.count, 48)
        XCTAssertGreaterThan(packets.reduce(0) { $0 + $1.translucent.count }, 0)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: prepared.0, openedAt: 0)
        let sky = try MetalRenderer(device: device, materials: prepared.0, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 640, height: 464, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var flight = FlightCamera()
        flight.position = SIMD3(-230.3, 150.3, 450.7)
        flight.yaw = -5.3
        flight.pitch = -5
        flight.keys = [ViewportKey.w]
        var poses = [flight]
        for tick in 1...24 {
            XCTAssertTrue(flight.advance(seconds: 1 / 60, time: Double(tick) / 60, fast: true))
            if tick % 8 == 0 { poses.append(flight) }
        }
        func frame(_ pose: FlightCamera, clouds: Bool) -> DrawableFrame {
            let camera = CameraSnapshot(position: pose.position, forward: pose.forward, aspect: Float(texture.width) / Float(texture.height), inputAt: nil)
            var frame = DrawableFrame(texture: texture, camera: camera)
            frame.time = 0
            frame.effectTime = 0
            frame.dimensionID = "minecraft:overworld"
            frame.biome = "minecraft:plains"
            frame.worldEnvironment = WorldEnvironment(time: 6000, raining: false, thundering: false)
            frame.view.dayTime = 6000
            frame.view.clouds = clouds
            frame.view.animatedTextures = false
            return frame
        }
        func pixels(_ frame: DrawableFrame, using renderer: MetalRenderer) async throws -> [UInt8] {
            let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
            }
            if let error { throw WorldError.invalid(error) }
            var result = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
            texture.getBytes(&result, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
            return result
        }
        func capture(_ pixels: [UInt8], suffix: String = "") throws {
            guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_REPORTED_RENDER_CAPTURE"] else { return }
            let directory = URL(fileURLWithPath: folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var rgba = pixels
            for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
            let name = ProcessInfo.processInfo.environment["STRUCTURA_REPORTED_RENDER_VARIANT"] ?? "restored"
            try ExportImages.png(rgba, width: texture.width, height: texture.height).write(to: directory.appendingPathComponent(name + suffix + ".png"))
        }
        var references: [(clear: [UInt8], clouds: [UInt8])] = []
        for pose in poses {
            let clear = try await pixels(frame(pose, clouds: false), using: sky)
            let clouds = try await pixels(frame(pose, clouds: true), using: sky)
            references.append((clear, clouds))
        }
        _ = await renderer.retain(Set(packets.map(\.address)), revision: 1)
        var installed = 0
        var records: [[String: Int]] = []
        var outlineRecords: [[String: Int]] = []
        for count in [1, 16, packets.count] {
            _ = try await renderer.install(Array(packets[installed..<count]), documentRevision: 0)
            installed = count
            for (index, pose) in poses.enumerated() {
                let clear = try await pixels(frame(pose, clouds: false), using: renderer)
                let shown = try await pixels(frame(pose, clouds: true), using: renderer)
                let expected = references[index]
                var skyPixels = 0
                var cloudPixels = 0
                var mismatches = 0
                var black = 0
                for y in 0..<(texture.height / 2) {
                    for x in 0..<texture.width {
                        let offset = (x + y * texture.width) * 4
                        let range = offset..<(offset + 3)
                        guard clear[range] == expected.clear[range] else { continue }
                        skyPixels += 1
                        if expected.clouds[range] != expected.clear[range] { cloudPixels += 1 }
                        if shown[range] != expected.clouds[range] { mismatches += 1 }
                        if shown[range].allSatisfy({ $0 <= 8 }) { black += 1 }
                    }
                }
                records.append([
                    "columns": count, "pose": index, "sky_pixels": skyPixels, "cloud_pixels": cloudPixels, "mismatches": mismatches, "black": black,
                ])
                XCTAssertGreaterThan(skyPixels, 20_000)
                XCTAssertGreaterThan(cloudPixels, 100)
                XCTAssertEqual(mismatches, 0, "\(count) columns, flight pose \(index)")
                XCTAssertEqual(black, 0, "\(count) columns, flight pose \(index)")
                if count == packets.count, index == 0 { try capture(shown) }
                let selection = BlockSelection(.init(x: -270, y: 62, z: 440), .init(x: -180, y: 80, z: 800))
                let upperSky = (texture.height / 2 - 8) * texture.width * 4
                for (kindIndex, kind) in ["selected", "pending", "hover"].enumerated() {
                    var submission = frame(pose, clouds: true)
                    switch kind {
                    case "selected": submission.selection = SelectionOverlay(selection: selection, preview: false, erase: false)
                    case "pending": submission.pending = selection
                    default: submission.hover = OutlineBox(selection)
                    }
                    let outlined = try await pixels(submission, using: renderer)
                    let differences = zip(outlined.prefix(upperSky), shown.prefix(upperSky)).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
                    let visible = zip(outlined, shown).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
                    outlineRecords.append([
                        "columns": count, "pose": index, "kind": kindIndex,
                        "changed_upper_sky_components": differences, "changed_frame_components": visible,
                    ])
                    XCTAssertEqual(differences, 0, "\(kind), \(count) columns, flight pose \(index): ground outlines must not reach the upper sky")
                    if count == packets.count, index == 0 { try capture(outlined, suffix: "-" + kind) }
                }
            }
        }
        for kind in 0..<3 {
            XCTAssertTrue(outlineRecords.contains { $0["kind"] == kind && $0["changed_frame_components", default: 0] > 0 }, "Outline must be visible")
        }
        for (index, file) in prepared.2.enumerated() {
            let hash = try await Task.detached { SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).description }.value
            XCTAssertEqual(hash, prepared.3[index], "Read-only replay must preserve the original region")
        }
        let report: [String: Any] = [
            "data_versions": prepared.4, "region_sha256": prepared.3, "columns": packets.count,
            "translucent_quads": packets.reduce(0) { $0 + $1.translucent.count }, "frames": records,
            "outline_kinds": ["selected", "pending", "hover"], "outline_frames": outlineRecords,
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_REPORTED_RENDER_CAPTURE"] {
            let name = ProcessInfo.processInfo.environment["STRUCTURA_REPORTED_RENDER_VARIANT"] ?? "restored"
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".json"), options: .atomic)
        }
        print("STRUCTURA_REPORTED_SKY=" + String(decoding: data, as: UTF8.self))
        await renderer.finish()
        await sky.finish()
    }
}
