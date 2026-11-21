import Analysis
import Foundation
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@MainActor final class ReportedIceReplayTests: XCTestCase {
    func testReadOnlyReportedIceCoordinatesAcrossRotationAndTerrainPaths() async throws {
        guard let output = ProcessInfo.processInfo.environment["STRUCTURA_ICE_REPLAY_OUTPUT"] else {
            throw XCTSkip("Opt-in read-only replay of the reported ice")
        }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let world = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/saves/A")
        guard FileManager.default.fileExists(atPath: world.path) else { throw XCTSkip("Reported world A is unavailable") }
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let prepared = try await Task.detached {
            let reader = AnvilReader(world: world)
            var columns: [ColumnAddress: ChunkColumn] = [:]
            for z in -46 ... -36 {
                for x in 184...194 {
                    let address = ColumnAddress(x: x, z: z)
                    columns[address] = try reader.read(address)
                }
            }
            var counts: [String: Int] = [:]
            var packets: [TerrainPacket] = []
            var probes: [SIMD3<Double>] = []
            var versions: Set<Int> = []
            let names: Set<String> = ["minecraft:ice", "minecraft:packed_ice", "minecraft:blue_ice", "minecraft:water", "minecraft:snow_block"]
            func state(_ point: BlockPosition) -> BlockState? {
                columns[point.column]?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15)
            }
            for address in columns.keys.sorted() where (185...193).contains(address.x) && (-45 ... -37).contains(address.z) {
                let column = columns[address]!
                versions.insert(column.dataVersion)
                for section in column.sections.values {
                    let relevant = section.palette.indices.filter { names.contains(section.palette[$0].name) }
                    guard !relevant.isEmpty else { continue }
                    for index in 0..<4096 {
                        let palette = Int(section.indices[index])
                        if relevant.contains(palette) { counts[section.palette[palette].name, default: 0] += 1 }
                        if section.palette[palette].name == "minecraft:ice" {
                            let point = BlockPosition(
                                x: address.x * 16 + (index & 15), y: section.y * 16 + (index >> 8), z: address.z * 16 + ((index >> 4) & 15))
                            let neighbors = [SIMD3<Int>.zero, .init(-1, 0, 0), .init(1, 0, 0), .init(0, 0, -1), .init(0, 0, 1)]
                            if neighbors.allSatisfy({
                                state(point + $0)?.name == "minecraft:ice" && state(point + $0 + SIMD3(0, 1, 0)) == .air
                            }) {
                                probes.append(SIMD3(Double(point.x) + 0.5, Double(point.y) + 1.01, Double(point.z) + 0.5))
                            }
                        }
                    }
                }
                packets.append(TerrainMesher.build(column, neighbors: columns, materials: materials))
            }
            return (packets, counts, versions.sorted(), columns.count, probes)
        }.value
        let packets = prepared.0
        XCTAssertEqual(packets.count, 81)
        XCTAssertGreaterThan(prepared.1["minecraft:ice", default: 0], 0)
        XCTAssertTrue(packets.flatMap(\.translucent).allSatisfy { $0.shape & 0x8000_0000 == 0 })
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        do {
            _ = await renderer.retain(Set(packets.map(\.address)), revision: 1)
            _ = try await renderer.install(packets, documentRevision: 0)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 800, height: 600, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let eye = SIMD3<Double>(3038.2, 72.7, -645.6)
            let pitch = 33.4 * Double.pi / 180
            let yaws = [20.4, 10.4, 30.4, 20.4]
            var frames: [[String: Any]] = []
            for saved in [false, true] {
                var first: [[UInt8]] = []
                var firstSamples: [Int: SIMD3<Float>] = [:]
                for (index, degrees) in yaws.enumerated() {
                    let yaw = degrees * .pi / 180
                    let forward = SIMD3<Float>(Float(-sin(yaw) * cos(pitch)), Float(-sin(pitch)), Float(cos(yaw) * cos(pitch)))
                    let camera = CameraSnapshot(position: eye, forward: forward, aspect: 4 / 3, inputAt: nil)
                    var paired: [[UInt8]] = []
                    for reference in [false, true] {
                        var frame = DrawableFrame(texture: target, camera: camera)
                        frame.time = 0
                        frame.effectTime = 0
                        frame.dimensionID = "minecraft:overworld"
                        frame.referenceTerrain = reference
                        frame.view.savedLighting = saved
                        frame.view.dayTime = 6000
                        frame.view.brightness = 0
                        frame.view.animatedTextures = false
                        frame.view.weatherMode = .clear
                        frame.view.clouds = false
                        frame.view.distanceFog = false
                        let began = ProcessInfo.processInfo.systemUptime
                        let gpu: Double = await withCheckedContinuation { done in
                            Task {
                                await renderer.draw(frame) { gpu, error in
                                    XCTAssertNil(error)
                                    done.resume(returning: gpu)
                                }
                            }
                        }
                        var pixels = [UInt8](repeating: 0, count: target.width * target.height * 4)
                        target.getBytes(&pixels, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
                        paired.append(pixels)
                        var record: [String: Any] = [
                            "saved_lighting": saved, "reference_terrain": reference, "yaw": degrees, "repeat": index == 3,
                            "gpu_ms": gpu, "draw_and_readback_ms": (ProcessInfo.processInfo.systemUptime - began) * 1000,
                            "sort_cpu_ms": await renderer.lastTransparencySortCPU,
                            "image_pixels_with_rgb_max_under_10": stride(from: 0, to: pixels.count, by: 4).filter {
                                max(pixels[$0], pixels[$0 + 1], pixels[$0 + 2]) < 10
                            }.count,
                        ]
                        if index == 0 { first.append(pixels) }
                        if index == 3 {
                            let repeated = difference(first[reference ? 1 : 0], pixels)
                            record["different_pixels_after_return"] = repeated
                            XCTAssertEqual(repeated, 0)
                        }
                        if index < 3, !reference {
                            let name = "ice-\(saved ? "world" : "editor")-\(index).png"
                            var rgba = pixels
                            for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
                            try ExportImages.png(rgba, width: target.width, height: target.height).write(to: directory.appendingPathComponent(name))
                            record["image"] = name
                        }
                        frames.append(record)
                    }
                    frames[frames.count - 1]["different_pixels_between_terrain_paths"] = difference(paired[0], paired[1])
                    let sampled = samples(prepared.4, camera: camera, pixels: paired[0], width: target.width, height: target.height)
                    if index == 0 { firstSamples = sampled }
                    if index == 1 || index == 2 {
                        let common = sampled.keys.filter { firstSamples[$0] != nil }.sorted()
                        XCTAssertGreaterThan(common.count, 100)
                        let deltas = common.map { key in
                            let delta = abs(sampled[key]! - firstSamples[key]!)
                            return max(delta.x, delta.y, delta.z)
                        }.sorted()
                        let luminance = SIMD3<Float>(0.2126, 0.7152, 0.0722)
                        let darkened = common.filter { key in
                            simd_dot(firstSamples[key]!, luminance) > 140 && simd_dot(sampled[key]!, luminance) < 70
                        }
                        XCTAssertTrue(darkened.isEmpty, "Previously bright ice probes became dark at yaw \(degrees)")
                        frames[frames.count - 1]["ice_surface_correspondence"] = [
                            "common_samples": common.count, "strong_darkening_samples": darkened.count,
                            "maximum_rgb_delta_p50": deltas.isEmpty ? 0 : deltas[deltas.count / 2],
                            "maximum_rgb_delta_p95": deltas.isEmpty ? 0 : deltas[min(deltas.count - 1, Int(Double(deltas.count - 1) * 0.95))],
                            "maximum_rgb_delta_maximum": deltas.last ?? 0,
                            "strong_darkening_points": darkened.prefix(8).map { key in
                                [prepared.4[key].x, prepared.4[key].y, prepared.4[key].z]
                            },
                        ]
                    }
                }
            }
            let report: [String: Any] = [
                "scope":
                    "Read-only bounded terrain replay of the reported world A ice coordinates; no entities, world edits, windows, live FPS or original screenshot comparison.",
                "pid": ProcessInfo.processInfo.processIdentifier, "viewport": [800, 600], "gpu": device.name,
                "world": world.path, "eye": [eye.x, eye.y, eye.z], "pitch": 33.4, "day_time": 6000, "brightness": 0,
                "loaded_columns_with_neighbor_halo": prepared.3, "rendered_columns": packets.count, "data_versions": prepared.2,
                "block_counts": prepared.1, "opaque_quads": packets.reduce(0) { $0 + $1.opaque.count },
                "ice_surface_probes": prepared.4.count,
                "translucent_quads": packets.reduce(0) { $0 + $1.translucent.count }, "packet_bytes": packets.reduce(0) { $0 + $1.byteCount },
                "resident_renderer_bytes": await renderer.bytes, "comparison": "Count a pixel when any RGB byte differs by more than 8; ignore alpha.",
                "frames": frames,
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
                to: directory.appendingPathComponent("ice-replay.json"))
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).reduce(0) { count, offset in
            count + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
        }
    }

    private func samples(_ points: [SIMD3<Double>], camera: CameraSnapshot, pixels: [UInt8], width: Int, height: Int) -> [Int: SIMD3<Float>] {
        var result: [Int: SIMD3<Float>] = [:]
        func color(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let offset = (y * width + x) * 4
            return SIMD3(Float(pixels[offset + 2]), Float(pixels[offset + 1]), Float(pixels[offset]))
        }
        for (index, point) in points.enumerated() {
            guard let projected = camera.project(point), abs(projected.x) < 0.94, abs(projected.y) < 0.94 else { continue }
            let x = (projected.x + 1) * Float(width) / 2 - 0.5
            let y = (1 - projected.y) * Float(height) / 2 - 0.5
            let left = Int(floor(x))
            let top = Int(floor(y))
            let u = x - Float(left)
            let v = y - Float(top)
            result[index] =
                (color(left, top) * (1 - u) + color(left + 1, top) * u) * (1 - v)
                + (color(left, top + 1) * (1 - u) + color(left + 1, top + 1) * u) * v
        }
        return result
    }
}
