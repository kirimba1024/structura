import Assets
import Foundation
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class TransparencyMeasurementsTests: XCTestCase {
    func testNativeWaterSortCPUAtAReady1280By720Frame() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_TRANSPARENCY_OUTPUT"] else { throw XCTSkip("Explicit native-water sort measurement") }
        let output = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 1280, height: 720, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var cases: [[String: Any]] = []
        let scenes = [("flat-source-water", 8), ("flowing-levels-0-through-7", 8), ("stained-glass", 8), ("ice", 34)]
        for (name, width) in scenes {
            let began = ProcessInfo.processInfo.systemUptime
            let cpu = ScenarioBenchmark.cpuTime()
            let packets = await Task.detached {
                let stone = BlockState(name: "minecraft:stone", properties: [:])
                let surface: [BlockState]
                switch name {
                case "ice": surface = [.init(name: "minecraft:ice", properties: [:])]
                case "stained-glass": surface = ["minecraft:red_stained_glass", "minecraft:blue_stained_glass"].map { .init(name: $0, properties: [:]) }
                case "flat-source-water": surface = [.init(name: "minecraft:water", properties: ["level": "0"])]
                default: surface = (0..<8).map { .init(name: "minecraft:water", properties: ["level": String($0)]) }
                }
                let states = [BlockState.air, stone] + surface
                var columns: [ColumnAddress: ChunkColumn] = [:]
                for z in 0..<width {
                    for x in 0..<width {
                        let address = ColumnAddress(x: x, z: z)
                        var indices = [UInt16](repeating: 0, count: 4096)
                        for i in 0..<256 {
                            indices[i] = 1
                            indices[i + 256] = UInt16(2 + (i % 16 + i / 16 + x + z) % surface.count)
                        }
                        columns[address] = ChunkColumn(
                            address: address, dataVersion: 3955,
                            sections: [0: SectionPage(y: 0, palette: states, indices: indices)], sourceBytes: 0, fingerprint: 0)
                    }
                }
                return columns.keys.sorted().map { TerrainMesher.build(columns[$0]!, neighbors: columns, materials: materials) }
            }.value
            XCTAssertTrue(packets.contains { !$0.translucent.isEmpty })
            let meshed = ProcessInfo.processInfo.systemUptime
            let meshCPU = ScenarioBenchmark.cpuTime() - cpu
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            _ = await renderer.retain(Set(packets.map(\.address)), revision: 1)
            _ = try await renderer.install(packets, documentRevision: 0)
            let resident = await renderer.bytes
            var modes: [[String: Any]] = []
            var firstReady: Double?
            for moving in [false, true] {
                var sort: [Double] = []
                var gpu: [Double] = []
                var completion: [Double] = []
                for index in 0..<63 {
                    let angle = moving ? Double(index) / 60 * Double.pi / 2 : 0
                    let scale = Double(width) / 8
                    let center = SIMD3<Double>(Double(width * 8), 1, Double(width * 8))
                    let eye = center + SIMD3(sin(angle) * 200 * scale, 120 * scale, -cos(angle) * 200 * scale)
                    var frame = DrawableFrame(
                        texture: target,
                        camera: CameraSnapshot(position: eye, forward: SIMD3<Float>(simd_normalize(center - eye)), aspect: 16 / 9, inputAt: nil))
                    frame.view.animatedTextures = false
                    frame.view.clouds = false
                    frame.view.weatherMode = .clear
                    frame.view.savedLighting = false
                    frame.view.distanceFog = false
                    frame.time = 0
                    let start = ProcessInfo.processInfo.systemUptime
                    let elapsed = await withCheckedContinuation { (done: CheckedContinuation<Double, Never>) in
                        Task {
                            await renderer.draw(frame) { milliseconds, error in
                                XCTAssertNil(error)
                                done.resume(returning: milliseconds)
                            }
                        }
                    }
                    if firstReady == nil { firstReady = (ProcessInfo.processInfo.systemUptime - began) * 1000 }
                    if index >= 3 {
                        sort.append(await renderer.lastTransparencySortCPU)
                        gpu.append(elapsed)
                        completion.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                    }
                }
                modes.append([
                    "camera": moving ? "orbit" : "stationary", "samples": sort.count,
                    "sort_cpu_ms": distribution(sort), "gpu_ms": distribution(gpu), "draw_to_completion_ms": distribution(completion),
                ])
            }
            cases.append([
                "case": name, "columns": packets.count, "surface_blocks": width * width * 256,
                "translucent_terrain_quads": packets.reduce(0) { $0 + $1.translucent.count }, "object_quads": packets.reduce(0) { $0 + $1.objects.count },
                "packet_bytes": packets.reduce(0) { $0 + $1.byteCount }, "resident_terrain_and_order_bytes": resident,
                "mesh_wall_ms": (meshed - began) * 1000, "mesh_process_cpu_ms": meshCPU, "first_ready_ms": firstReady ?? 0, "modes": modes,
            ])
            await renderer.finish()
        }
        let report: [String: Any] = [
            "status": "completed", "pid": ProcessInfo.processInfo.processIdentifier, "viewport": [1280, 720], "gpu": device.name,
            "scope":
                "One Release process. Native Java 1.21.1 water and stained glass on 128x128 blocks, ice on 544x544 blocks. Three warmups and 60 frames per camera mode. Offscreen, with one mesh and upload per surface.",
            "cases": cases,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
            to: output.appendingPathComponent("water-sort.json"), options: .atomic)
    }

    private func distribution(_ samples: [Double]) -> [String: Any] {
        let values = samples.sorted()
        return [
            "p50": values[values.count / 2], "p95": values[min(values.count - 1, Int(Double(values.count - 1) * 0.95))], "maximum": values.last ?? 0,
            "samples": samples,
        ]
    }
}
