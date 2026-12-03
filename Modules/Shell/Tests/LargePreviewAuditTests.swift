import Assets
import Concurrency
import Darwin
import Diagnostics
import Formats
import Meshing
import Metal
import Synchronization
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Rendering

@MainActor final class LargePreviewAuditTests: XCTestCase {
    func testLargeBodiesWithTransparencyAndEntitiesKeepTheirFramesAndReleaseTheirHandles() async throws {
        let scenario = LargePreviewAuditScenario()
        let (outcome, memory) = await ProcessMemory.observing(every: .milliseconds(10)) { try await scenario.exercise() }
        var report: [String: Any]
        switch outcome {
        case .success(let data):
            report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            report["status"] = "complete"
        case .failure(let error):
            report = ["status": "failed", "reason": error.localizedDescription]
        }
        report["memory"] = memory.fields
        report["scope"] = "Headless preparation and completed 128x96/192x144 frames; sampled process memory, not exact peak or hardware input-to-present"
        #if DEBUG
            report["configuration"] = "Debug"
        #else
            report["configuration"] = "Release"
        #endif
        report["process_bundle"] = Bundle.main.bundleIdentifier as Any? ?? NSNull()
        report["native_input_to_present_ms"] = NSNull()
        report["whole_system_energy_joules"] = NSNull()
        report["energy_scope"] = "Kernel-accounted process CPU energy from RUSAGE_INFO_V6; excludes GPU, display and other processes"
        XCTAssertFalse(memory.samplingCancelled)
        XCTAssertEqual(memory.unavailableSamples, 0)
        if let output = ProcessInfo.processInfo.environment["STRUCTURA_PREVIEW_AUDIT_OUTPUT"] {
            try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: output).appendingPathComponent("large-preview-cycles.json"))
        }
        _ = try outcome.get()
    }

    func testCancelledUploadStopsBeforeAllocatingTheLargeBody() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [.init(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let entered = expectation(description: "Preview mask upload held")
        let release = DispatchSemaphore(value: 0)
        let allocations = Mutex(0)
        defer { release.signal() }
        let renderer = try MetalRenderer(
            device: device, materials: materials, openedAt: 0,
            geometryAllocator: { bytes in
                let first = allocations.withLock {
                    $0 += 1
                    return $0 == 1
                }
                if first {
                    entered.fulfill()
                    guard release.wait(timeout: .now() + 5) == .success else { return nil }
                }
                return device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
            })
        let vertex = PreviewVertex(position: .zero, texture: .zero, color: .init(repeating: 1))
        let geometry = PreviewGeometry(vertices: Array(repeating: vertex, count: 6 * 4096), origin: .zero, changedCells: 1)
        let task = Task { try await renderer.prepareEditorPreview(geometry) }
        await fulfillment(of: [entered], timeout: 5)
        task.cancel()
        release.signal()
        do {
            _ = try await task.value
            XCTFail("Cancelled upload returned a preview")
        } catch is CancellationError {}
        XCTAssertEqual(allocations.withLock { $0 }, 1)
        await renderer.finish()
    }
}

@MainActor private final class LargePreviewAuditScenario {
    private let pool = WorkPool(name: "Large preview audit", count: 1)

    func exercise() async throws -> Data {
        let materials = try await pool.run { try TestResources.java1211Materials() }
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let allocations = PreviewAuditAllocations()
        let renderer = try MetalRenderer(
            device: device, materials: materials, openedAt: 0,
            geometryAllocator: { bytes in allocations.allocate(bytes, device: device) })
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        var records: [[String: Any]] = []
        var resources: [PreviewAuditResourceReference] = []
        do {
            for (kind, size) in [("dense", SIMD3(64, 32, 64)), ("mixed", SIMD3(48, 32, 48)), ("transparent", SIMD3(64, 16, 64))] {
                let began = ProcessInfo.processInfo.systemUptime
                let cpu = ScenarioBenchmark.cpuTime()
                let energy = previewAuditCPUEnergy()
                let value = try await pool.run { try previewAuditValue(size: size, kind: kind) }
                let prepared = try await pool.runCancellable { check in
                    try PlacementPreview.build(value, includeAir: false, creatures: true, materials: materials, check: check)
                }
                let preparation = (ProcessInfo.processInfo.systemUptime - began) * 1000
                let preparationCPU = ScenarioBenchmark.cpuTime() - cpu
                let preparationEnergy = previewAuditEnergyDifference(energy)
                XCTAssertFalse(prepared.geometry.vertices.isEmpty)
                XCTAssertLessThanOrEqual(prepared.geometry.vertices.count, PreviewGeometry.vertexLimit)
                if kind == "dense" {
                    var area = SIMD3<Float>.zero
                    var interior: [[SIMD3<Float>]] = []
                    let tolerance = Float(max(size.x, size.y, size.z)) * Float.ulpOfOne * 4
                    for index in stride(from: 0, to: prepared.geometry.vertices.count, by: 3) {
                        let triangle = (0..<3).map { offset -> SIMD3<Float> in
                            SIMD3<Float>(prepared.geometry.position(at: index + offset) - prepared.geometry.origin.vector)
                        }
                        let exterior = (0..<3).contains { axis in
                            [Float(0), Float(size[axis])].contains { plane in triangle.allSatisfy { abs($0[axis] - plane) <= tolerance } }
                        }
                        if !exterior, interior.count < 8 { interior.append(triangle) }
                        area += abs(simd_cross(triangle[1] - triangle[0], triangle[2] - triangle[0])) * 0.5
                    }
                    XCTAssertTrue(interior.isEmpty, "Dense body has interior triangles: \(interior)")
                    let expected = SIMD3(Float(2 * size.y * size.z), Float(2 * size.x * size.z), Float(2 * size.x * size.y))
                    for axis in 0..<3 { XCTAssertEqual(area[axis], expected[axis], accuracy: 0.01) }
                }
                var entityVertices = 0
                if kind == "mixed" {
                    XCTAssertEqual(value.entities?.first?["Foreign"], .long(9_007_199_254_740_993))
                    let blocks = try await pool.runCancellable { check in
                        try PlacementPreview.build(value, includeAir: false, creatures: false, materials: materials, check: check)
                    }
                    entityVertices = prepared.geometry.vertices.count - blocks.geometry.vertices.count
                    XCTAssertGreaterThan(entityVertices, 0)
                }
                for cycle in 0..<3 {
                    let result = try await exerciseCycle(
                        prepared, kind: kind, cycle: cycle, device: device, renderer: renderer, reference: reference)
                    resources.append(result.resource)
                    _ = renderer.resolvePreview(nil)
                    _ = reference.resolvePreview(nil)
                    let remaining = resources.filter { $0.value != nil }.count
                    XCTAssertEqual(remaining, 0)
                    XCTAssertEqual(allocations.liveBuffers, 0)
                    var row = result.fields
                    row["body_preparation_wall_ms"] = preparation
                    row["body_preparation_process_cpu_ms"] = preparationCPU
                    row["body_preparation_cpu_energy_joules"] = preparationEnergy as Any? ?? NSNull()
                    row["extent"] = [size.x, size.y, size.z]
                    row["cells"] = value.indices.count
                    row["entity_roots"] = value.entities?.count ?? 0
                    row["entity_vertices"] = entityVertices
                    row["block_entities"] = value.objects.count
                    row["vertex_count"] = prepared.geometry.vertices.count
                    row["live_handles_after_cycle"] = remaining
                    row["live_body_and_mask_buffers_after_cycle"] = allocations.liveBuffers
                    row["memory_after_cycle"] = ProcessMemory.read()?.fields as Any? ?? NSNull()
                    row["device_allocated_bytes_after_cycle"] = device.currentAllocatedSize
                    records.append(row)
                }
            }
            await renderer.finish()
            await reference.finish()
        } catch {
            await renderer.finish()
            await reference.finish()
            throw error
        }
        XCTAssertTrue(resources.allSatisfy { $0.value == nil })
        return try JSONSerialization.data(
            withJSONObject: [
                "pid": ProcessInfo.processInfo.processIdentifier, "cases": records, "live_handles_after_finish": resources.filter { $0.value != nil }.count,
                "device_allocated_bytes_after_finish": device.currentAllocatedSize,
                "memory_after_finish": ProcessMemory.read()?.fields as Any? ?? NSNull(),
            ], options: [.prettyPrinted, .sortedKeys])
    }

    private func exerciseCycle(
        _ body: PlacementPreview, kind: String, cycle: Int, device: any MTLDevice, renderer: MetalRenderer, reference: MetalRenderer
    ) async throws -> (resource: PreviewAuditResourceReference, fields: [String: Any]) {
        let before = device.currentAllocatedSize
        let began = ProcessInfo.processInfo.systemUptime
        let cpu = ScenarioBenchmark.cpuTime()
        let energy = previewAuditCPUEnergy()
        let preparation = try await renderer.prepareEditorPreview(body.geometry)
        let ready = try XCTUnwrap(preparation)
        let uploaded = (ProcessInfo.processInfo.systemUptime - began) * 1000
        let handle = PreviewAuditResourceReference(ready.resource)
        let origin = BlockPosition(x: -17 + cycle * 16, y: 15 - cycle, z: 16)
        let moved = ready.placed(at: origin, size: body.size)
        let preview = try XCTUnwrap(renderer.resolvePreview(moved))
        let referencePreparation = try await reference.prepareEditorPreview(body.geometry)
        let fresh = try XCTUnwrap(referencePreparation).placed(at: origin, size: body.size)
        let expected = try XCTUnwrap(reference.resolvePreview(fresh))
        if kind != "dense" { XCTAssertNotNil(preview.translucent) }
        let width = cycle % 2 == 0 ? 128 : 192
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: width * 3 / 4, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var wall: [Double] = []
        var gpu: [Double] = []
        var differences: [Int] = []
        for side in 0..<3 {
            let blank = await draw(renderer, target: target, origin: origin, size: body.size, side: side, preview: nil)
            let actual = await draw(renderer, target: target, origin: origin, size: body.size, side: side, preview: preview)
            let baseline = await draw(reference, target: target, origin: origin, size: body.size, side: side, preview: expected)
            let difference = zip(actual.pixels, baseline.pixels).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
            XCTAssertEqual(difference, 0, "\(kind), cycle \(cycle), side \(side)")
            XCTAssertFalse(actual.pixels.elementsEqual(blank.pixels), "The preview must be visible")
            differences.append(difference)
            wall.append(actual.wall)
            gpu.append(actual.gpu)
        }
        return (
            handle,
            [
                "kind": kind, "cycle": cycle, "viewport": [target.width, target.height], "upload_ms": uploaded,
                "cycle_process_cpu_ms": ScenarioBenchmark.cpuTime() - cpu,
                "cycle_cpu_energy_joules": previewAuditEnergyDifference(energy) as Any? ?? NSNull(),
                "preview_bytes": preview.byteCount, "transparent_vertices": preview.translucent?.count ?? 0,
                "device_allocated_bytes_before": before, "device_allocated_bytes_ready": device.currentAllocatedSize,
                "frame_wall_ms": wall, "frame_gpu_ms": gpu, "byte_differences_to_fresh_preview": differences,
                "frame_wall_summary_ms": previewAuditDistribution(wall), "frame_gpu_summary_ms": previewAuditDistribution(gpu),
            ]
        )
    }

    private func draw(
        _ renderer: MetalRenderer, target: any MTLTexture, origin: BlockPosition, size: SIMD3<Int>, side: Int, preview: RenderPreview?
    ) async -> (pixels: [UInt8], gpu: Double, wall: Double) {
        let focus = origin.vector + SIMD3<Double>(size) / 2
        let distance = Double(max(size.x, size.y, size.z)) * 1.6
        let offset = [SIMD3<Double>(1, 0.7, 1), .init(-1, 0.6, 1), .init(0.7, 1, -1)][side] * distance
        let eye = focus + offset
        let camera = CameraSnapshot(position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: target, camera: camera, preview: preview)
        frame.time = 0
        frame.view.animatedTextures = false
        frame.view.weatherMode = .clear
        frame.view.clouds = false
        frame.view.effectPreviews = false
        frame.showsPendingEdits = false
        let began = ProcessInfo.processInfo.systemUptime
        let gpu = await withCheckedContinuation { (done: CheckedContinuation<Double, Never>) in
            Task {
                await renderer.draw(frame) { gpu, error in
                    XCTAssertNil(error)
                    done.resume(returning: gpu)
                }
            }
        }
        var pixels = [UInt8](repeating: 0, count: target.width * target.height * 4)
        target.getBytes(&pixels, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
        return (pixels, gpu, (ProcessInfo.processInfo.systemUptime - began) * 1000)
    }
}

private final class PreviewAuditAllocations: Sendable {
    private struct Reference: @unchecked Sendable { weak var buffer: (any MTLBuffer)? }
    private let references = Mutex<[Reference]>([])

    func allocate(_ bytes: UnsafeRawBufferPointer, device: any MTLDevice) -> (any MTLBuffer)? {
        guard let buffer = device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared) else { return nil }
        references.withLock { $0.append(Reference(buffer: buffer)) }
        return buffer
    }

    var liveBuffers: Int { references.withLock { $0.filter { $0.buffer != nil }.count } }
}

func previewAuditCPUEnergy() -> UInt64? {
    var usage = rusage_info_v6()
    let result = withUnsafeMutablePointer(to: &usage) {
        proc_pid_rusage(getpid(), RUSAGE_INFO_V6, UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
    }
    guard result == 0, usage.ri_energy_nj > 0 else { return nil }
    return usage.ri_energy_nj
}

func previewAuditEnergyDifference(_ before: UInt64?) -> Double? {
    guard let before, let after = previewAuditCPUEnergy(), after >= before else { return nil }
    return Double(after - before) / 1e9
}

func previewAuditDistribution(_ values: [Double]) -> [String: Double] {
    guard !values.isEmpty else { return [:] }
    let ordered = values.sorted()
    return [
        "p50": ordered[(ordered.count - 1) / 2], "p95": ordered[Int(Double(ordered.count - 1) * 0.95)],
        "p99": ordered[Int(Double(ordered.count - 1) * 0.99)], "maximum": ordered.last!,
    ]
}

@MainActor private final class PreviewAuditResourceReference {
    weak var value: PreparedPreview.Resource?
    init(_ value: PreparedPreview.Resource) { self.value = value }
}

func previewAuditValue(size: SIMD3<Int>, kind: String) throws -> BlockClipboard {
    let palette = try ["air", "stone", "glass", "ice", "water[level=0]", "birch_leaves[persistent=true]", "oak_slab[type=bottom]", "chest"].map {
        try BlockCatalog.resolve("minecraft:" + $0)
    }
    var indices = (0..<size.x * size.y * size.z).map { index -> UInt32 in
        let x = index % size.x
        let z = index / size.x % size.z
        let y = index / (size.x * size.z)
        if kind == "sparse" { return x % 8 == 1 && y % 8 == 1 && z % 8 == 1 ? 1 : BlockClipboard.omitted }
        if kind == "dense" { return 1 }
        if kind == "transparent" { return x < size.x / 2 ? 2 : 3 }
        if y == 0 { return 1 }
        if y < 6, x < size.x / 2, z < size.z / 2 { return 4 }
        if x == size.x / 2, y < size.y - 3, z < size.z * 3 / 4 { return 2 }
        if x > size.x / 2 + 2, y < size.y / 2, z < size.z / 4 { return 5 }
        if y == 1, z > size.z / 2 { return 6 }
        return 0
    }
    var objects: [BlockEntity] = []
    var entities: [NBT] = []
    if kind == "mixed" {
        let chest = BlockPosition(x: 2, y: 1, z: size.z - 3)
        indices[chest.x + chest.z * size.x + chest.y * size.x * size.z] = 7
        objects.append(.init(position: chest, data: .compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, [])])))
        let position: NBT = .list(type: 6, [.double(Double(size.x / 2) + 2.5), .double(2), .double(Double(size.z) - 4.5)])
        entities = [
            .compound(["id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]), "Pos": position, "Foreign": .long(9_007_199_254_740_993)]),
            .compound([
                "id": .string("minecraft:item"), "UUID": .ints([5, 6, 7, 8]), "Pos": position,
                "Item": .compound(["id": .string("minecraft:egg"), "count": .int(3)]),
            ]),
        ]
    }
    return BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: objects, entities: entities)
}
