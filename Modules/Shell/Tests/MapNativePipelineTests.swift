import Assets
import Concurrency
import CryptoKit
import Diagnostics
import Document
import MapsCore
import Meshing
import Metal
import Streaming
import TestSupport
import WorldModel
import XCTest

@testable import Maps
@testable import Shell

@MainActor final class MapNativePipelineTests: XCTestCase {
    func testNativeSurfaceMemoryEditAndRestoreMatchFreshGPUAndExactPicks() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let region = world.appendingPathComponent("region/r.0.0.mca")
        let original = try Data(contentsOf: region)
        _ = try await exercise(world: world, large: false)
        XCTAssertEqual(try Data(contentsOf: region), original)
    }

    func testReadOnlyR32SurfaceFromWorldInputThroughGPUAndMemoryEdits() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_WORKING_SET_WORLD"],
            let output = ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"]
        else { throw XCTSkip("Set the read-only native map world and performance output") }
        let world = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let folder = URL(fileURLWithPath: output).standardizedFileURL.resolvingSymlinksInPath()
        guard !folder.pathComponents.starts(with: world.pathComponents) else {
            throw WorldError.invalid("Map measurement output must stay outside its source world")
        }
        let report = try await exercise(world: world, large: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try report.write(to: folder.appendingPathComponent("native-map-pipeline.json"), options: .atomic)
    }

    private func exercise(world: URL, large: Bool) async throws -> Data {
        let sourceBefore = try sourceSignature(world)
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MapMetalRenderer(device: device)
        let store = WorldStore(world: world)
        let overview = MapOverview(store: store, materials: materials)
        let worker = WorkPool(name: "Native map reference", count: 1)
        let position = large ? SIMD3<Double>(-944.6, 156.5, 444.9) : SIMD3<Double>(8, 80, 8)
        let center = ColumnAddress(x: Int(floor(position.x / 16)), z: Int(floor(position.z / 16)))
        let bounds = large ? nil : BlockSelection(.init(x: 0, y: -64, z: 0), .init(x: 15, y: 319, z: 15))
        await store.setCartographyCenter(center)
        await overview.setLocalCenter(center)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        do {
            let start = ProcessInfo.processInfo.systemUptime
            let cpu = ScenarioBenchmark.cpuTime()
            let (readResult, readMemory) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
                var generated = 0
                let radius = large ? 32 : 0
                for z in -radius...radius {
                    for x in -radius...radius where x * x + z * z <= radius * radius {
                        do { if try await store.read(center.offset(x, z)) != nil { generated += 1 } } catch WorldError.notGenerated {}
                    }
                }
                await overview.waitUntilIdle()
                return generated
            }
            let readMS = (ProcessInfo.processInfo.systemUptime - start) * 1000
            let readCPU = ScenarioBenchmark.cpuTime() - cpu
            let generated = try readResult.get()
            XCTAssertGreaterThan(generated, 0)
            let readStats = await store.statistics()
            let decodeStats = await store.cartographyStatistics()
            var samples: [Data] = []
            for offset in large ? [0, 0, 16, 0, 512, 0] : [0, 0] {
                let geometry = LocalMapGeometry.surface(at: position + SIMD3(Double(offset), 0, 0), height: .overworld, bounds: bounds)
                samples.append(
                    try await sample(
                        label: "offset \(offset)", geometry: geometry, overview: overview, materials: materials, renderer: renderer, worker: worker))
            }
            let geometry = LocalMapGeometry.surface(at: position, height: .overworld, bounds: bounds)
            let columns = try await store.cartographyColumns([center])
            let original = try XCTUnwrap(columns[center])
            let history = await overview.historyTiles
            let surface = try XCTUnwrap(history[center]?.tile)
            let heights = try XCTUnwrap(surface.heights)
            let index = try XCTUnwrap(heights.indices.first { heights[$0] != Int32.min && surface.known?[$0] != 0 })
            let point = BlockPosition(x: center.x * 16 + index % 16, y: Int(heights[index]), z: center.z * 16 + index / 16)
            for iteration in 0..<(large ? 6 : 2) {
                samples.append(
                    try await sample(
                        label: iteration % 2 == 0 ? "memory edit" : "memory restore", geometry: geometry, overview: overview, materials: materials,
                        renderer: renderer, worker: worker, edit: (original, point, iteration % 2 == 0)))
            }
            let finalReads = await store.statistics()
            let finalDecodes = await store.cartographyStatistics()
            XCTAssertEqual(finalReads.reads, readStats.reads)
            let sourceAfter = try sourceSignature(world)
            XCTAssertEqual(sourceAfter, sourceBefore)
            let report: [String: Any] = [
                "scope": large
                    ? "Read-only native R32 Surface with GPU readback and memory-only edit/restore"
                    : "One-column native Surface fixture through the same pipeline",
                "world": world.path, "generated_columns": generated, "read_decode_surface_ms": readMS, "read_decode_surface_cpu_ms": readCPU,
                "source_memory": readMemory.fields, "source_signature_sha256": SHA256.hash(data: sourceBefore).description,
                "reads_before_frames": readStats.reads, "reads_after_frames": finalReads.reads,
                "cartography_decodes_before_frames": decodeStats.decodes, "cartography_decodes_after_frames": finalDecodes.decodes,
                "samples": try samples.map { try JSONSerialization.jsonObject(with: $0) },
                "limits": [
                    "Source metadata (region/sidecar size and modification time, plus level.dat) is unchanged; no Save or source write is submitted.",
                    "Source preparation, raster/frame build, upload preparation and upload/draw/readback are distinct; no physical present or energy is measured.",
                    "Memory is sampled at 10 ms and is a lower bound on the operation peak. Reference validation is outside each observed frame operation.",
                    "Fresh full CPU/GPU references validate results, not a latency baseline; allocator and OS page caches are uncontrolled.",
                ],
            ]
            await overview.stop()
            return try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        } catch {
            await overview.stop()
            throw error
        }
    }

    private func sample(
        label: String, geometry: MapGeometry, overview: MapOverview, materials: MaterialLibrary, renderer: MapMetalRenderer, worker: WorkPool,
        edit: (ChunkColumn, BlockPosition, Bool)? = nil
    ) async throws -> Data {
        let cache = await overview.rasterCache
        let before = cache.statistics
        let thermal = ProcessInfo.processInfo.thermalState.rawValue
        let (result, memory) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
            let start = ProcessInfo.processInfo.systemUptime
            let cpu = ScenarioBenchmark.cpuTime()
            if let (original, point, changed) = edit {
                let tile = try await worker.runCancellable { check in
                    let column = changed ? try Self.replacingSurfaceBlock(original, at: point) : original
                    try check()
                    var colors: [BlockState: UInt32] = [:]
                    return try MapOverviewColumn.build(column, materials: materials, colors: &colors, includeVolume: false)
                }
                await overview.record(tile)
            }
            let inputEnd = ProcessInfo.processInfo.systemUptime
            let prepared = await overview.project(geometry, view: DocumentView(), revision: 1)
            let frame = try XCTUnwrap(prepared)
            let frameEnd = ProcessInfo.processInfo.systemUptime
            var state = renderer.textureState
            let update = try state.update(frame)
            let uploadStart = ProcessInfo.processInfo.systemUptime
            let image = try autoreleasepool {
                try renderer.prepare(update, state: state)
                return try renderer.snapshot(frame: frame, region: frame.region, width: geometry.width, height: geometry.height)
            }
            let end = ProcessInfo.processInfo.systemUptime
            let fields: [String: Any] = [
                "label": label, "input_prepare_ms": (inputEnd - start) * 1000, "raster_frame_ms": (frameEnd - inputEnd) * 1000,
                "upload_prepare_ms": (uploadStart - frameEnd) * 1000, "upload_draw_readback_ms": (end - uploadStart) * 1000,
                "total_ms": (end - start) * 1000, "cpu_ms": ScenarioBenchmark.cpuTime() - cpu,
                "width": geometry.width, "height": geometry.height, "known_pixels": frame.known?.filter { $0 == 255 }.count ?? 0,
                "texture_tiles": frame.textures?.tiles.count ?? 0, "upload_bytes": update.byteCount,
                "color_patches": update.colors.count, "index_patches": update.indices.count, "texture_allocations": renderer.textureAllocations,
                "thermal_before": thermal, "thermal_after": ProcessInfo.processInfo.thermalState.rawValue,
            ]
            return (frame, image, try JSONSerialization.data(withJSONObject: fields))
        }
        let (frame, image, data) = try result.get()
        let sources = await overview.historyTiles.values.map(\.tile).filter {
            $0.address.x * 16 <= geometry.high.x && $0.address.x * 16 + 15 >= geometry.low.x
                && $0.address.z * 16 <= geometry.high.z && $0.address.z * 16 + 15 >= geometry.low.z
        }
        let reference = try await worker.runCancellable { check in
            try MapHistoryRaster.build(sources, geometry: geometry, materials: materials, check: check, nativeTextures: true)
        }
        XCTAssertEqual(frame.pixels, reference.pixels)
        XCTAssertEqual(frame.depths, reference.depths)
        XCTAssertEqual(frame.known, reference.known)
        XCTAssertEqual(frame.terrainHeights, reference.terrainHeights)
        for y in stride(from: 0, to: geometry.height, by: max(1, geometry.height / 16)) {
            for x in stride(from: 0, to: geometry.width, by: max(1, geometry.width / 16)) {
                let px = (Double(x) + 0.5) / Double(geometry.width)
                let py = (Double(y) + 0.5) / Double(geometry.height)
                XCTAssertEqual(frame.exactPosition(x: px, z: py), reference.exactPosition(x: px, z: py))
            }
        }
        let expected = try autoreleasepool {
            try MapMetalRenderer(device: renderer.device).snapshot(frame: reference, region: reference.region, width: geometry.width, height: geometry.height)
        }
        XCTAssertEqual(image.pixels, expected.pixels)
        XCTAssertEqual(memory.unavailableSamples, 0)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let after = cache.statistics
        fields["builds"] = after.builds - before.builds
        fields["hits"] = after.hits - before.hits
        fields["cache_bytes"] = after.bytes
        fields["cache_entries"] = after.entries
        fields["memory"] = memory.fields
        return try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
    }

    nonisolated private static func replacingSurfaceBlock(_ original: ChunkColumn, at point: BlockPosition) throws -> ChunkColumn {
        let page = try XCTUnwrap(original.sections[point.section])
        let current = page.state(point.x & 15, point.y & 15, point.z & 15)
        let replacement = BlockState(name: current.name == "minecraft:gold_block" ? "minecraft:diamond_block" : "minecraft:gold_block", properties: [:])
        var palette = page.palette
        palette.append(replacement)
        var indices = Array(page.indices)
        indices[(point.x & 15) + (point.z & 15) * 16 + (point.y & 15) * 256] = UInt16(palette.count - 1)
        var sections = original.sections
        sections[page.y] = SectionPage(y: page.y, palette: palette, indices: indices)
        return ChunkColumn(
            address: original.address, dataVersion: original.dataVersion, sections: sections, sourceBytes: original.sourceBytes,
            fingerprint: original.fingerprint,
            entities: original.entities, blockEntities: original.blockEntities, biomes: original.biomes, generationStatus: original.generationStatus,
            quarantined: original.quarantined, light: original.light, lightIssues: original.lightIssues, motionBlocking: original.motionBlocking)
    }

    private func sourceSignature(_ world: URL) throws -> Data {
        let region = world.appendingPathComponent("region")
        var files = try FileManager.default.contentsOfDirectory(at: region, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
            .filter { ["mca", "mcc"].contains($0.pathExtension) }
        let level = world.appendingPathComponent("level.dat")
        if FileManager.default.fileExists(atPath: level.path) { files.append(level) }
        let values = try files.sorted { $0.path < $1.path }.map { file -> [String: Any] in
            let value = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return ["path": file.path, "bytes": try XCTUnwrap(value.fileSize), "modified": try XCTUnwrap(value.contentModificationDate).timeIntervalSince1970]
        }
        return try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
    }
}
