import Assets
import Diagnostics
import Document
import Editing
import Foundation
import Metal
import Rendering
import Synchronization
import Voxel
import WorldModel
import XCTest

@MainActor final class IsolationLocalMeasurementTests: XCTestCase {
    func testMeasureOnePaintAcross64IsolatedColumns() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            (environment["TEST_RUNNER_STRUCTURA_ISOLATION_LOCAL_MEASUREMENT"] ?? environment["STRUCTURA_ISOLATION_LOCAL_MEASUREMENT"]) == "1",
            "Explicit bounded Isolate measurement")
        let output = try XCTUnwrap(
            environment["TEST_RUNNER_STRUCTURA_ISOLATION_LOCAL_OUTPUT"] ?? environment["STRUCTURA_ISOLATION_LOCAL_OUTPUT"], "Measurement output is required")
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let indices = (0..<4096).map { UInt16($0 >> 8 < 8 ? 1 : 0) }
        let page = SectionPage(y: 0, palette: [.air, stone], indices: indices)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for z in 0..<8 {
            for x in 0..<8 {
                let address = ColumnAddress(x: x, z: z)
                columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 1)
            }
        }
        let sources = columns
        let reads = Mutex(0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/isolate-local-measurement")) { address in
            reads.withLock { $0 += 1 }
            return sources[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let uploads = Mutex<[(packets: Int, bytes: Int, milliseconds: Double)]>([])
        let editing = EditingSession(
            document: document,
            showIsolation: { packets in
                let started = ContinuousClock.now
                let result = try await renderer.prepareEditorIsolation(packets)
                let elapsed = started.duration(to: .now)
                uploads.withLock {
                    $0.append((packets.count, packets.reduce(0) { $0 + $1.byteCount }, Self.milliseconds(elapsed)))
                }
                return result
            }
        ) { _ in }
        editing.exportMaterials = materials
        let bounds = BlockSelection(.zero, .init(x: 127, y: 15, z: 127))
        let opened = ContinuousClock.now
        editing.isolation = bounds
        await editing.isolationWork.wait()
        let initialMilliseconds = Self.milliseconds(opened.duration(to: .now))
        XCTAssertNotNil(editing.isolatedTerrain, editing.statusModel.message)
        let point = BlockPosition(x: 63, y: 8, z: 63)
        _ = try await document.fill(BlockSelection(point, point), with: stone, id: UUID())
        let beforeReads = reads.withLock { $0 }
        let before = try XCTUnwrap(ProcessMemory.read()).fields
        let painted = ContinuousClock.now
        editing.updateIsolationGeometry()
        await editing.isolationWork.wait()
        let readyMilliseconds = Self.milliseconds(painted.duration(to: .now))
        let after = try XCTUnwrap(ProcessMemory.read()).fields
        let render = try XCTUnwrap(renderer.resolveIsolation(editing.isolatedTerrain), editing.statusModel.message)
        let upload = try XCTUnwrap(uploads.withLock { $0.last })
        XCTAssertEqual(upload.packets, 64)
        XCTAssertTrue(editing.isolationMask?.contains(point) == true)
        let result: [String: Any] = [
            "columns": 64, "cells": 262_144, "initial_ready_ms": initialMilliseconds, "paint_ready_ms": readyMilliseconds,
            "source_reads": reads.withLock { $0 } - beforeReads, "mesh_calls": editing.isolationGeometry?.rebuilt.count ?? upload.packets,
            "retained_cache_bytes": editing.isolationGeometry?.cacheByteCount ?? 0,
            "upload_packets": upload.packets, "packet_bytes": upload.bytes, "upload_ready_ms": upload.milliseconds,
            "gpu_isolation_bytes": render.byteCount, "gpu_allocated_bytes": device.currentAllocatedSize,
            "memory_before": before, "memory_after": after,
        ]
        try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]).write(to: URL(fileURLWithPath: output), options: .atomic)
        var line = Data("\nSTRUCTURA_ISOLATION_LOCAL_SAMPLE ".utf8)
        line.append(try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]))
        line.append(10)
        try FileHandle.standardOutput.write(contentsOf: line)
        await editing.finish()
        await renderer.finish()
    }

    private nonisolated static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}
