import Assets
import Formats
import Foundation
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class ModelLightingMeasurementsTests: XCTestCase {
    func testColumnAndPreviewCostForCubesPartialFacesAndFlatLight() async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        var rows: [[String: Any]] = []
        for name in ["stone", "stone_slab[type=bottom]", "sea_lantern"] {
            let state = try BlockCatalog.resolve(name)
            let (column, before, after, groups, point) = try await Task.detached {
                let point = BlockPosition(x: 8, y: 2, z: 8)
                var states: [BlockPosition: BlockState] = [:]
                for y in stride(from: 0, through: 4, by: 2) {
                    for z in stride(from: 0, to: 16, by: 2) {
                        for x in stride(from: 0, to: 16, by: 2) { states[.init(x: x, y: y, z: z)] = state }
                    }
                }
                let before = MeshColumnsFixture.columns(states, around: point) { UInt8(($0.x & 15) << 4 | ($0.z & 15)) }
                let edit = RegionEdit(selection: BlockSelection(point, point), state: .air)
                states[point] = nil
                let after = MeshColumnsFixture.replacingBlocks(states, in: before)
                return (try XCTUnwrap(after[point.column]), before, after, try EditPreview.groups([edit]), point)
            }.value
            let result = try await Task.detached {
                let cache = RenderBlockCache(materials: materials)
                var columns: [Double] = []
                var previews: [Double] = []
                var packet = TerrainMesher.build(column, neighbors: after, materials: materials, blocks: cache)
                var preview = PreviewGeometry(vertices: [], origin: point, changedCells: 0)
                for index in 0..<45 {
                    let start = ProcessInfo.processInfo.systemUptime
                    packet = TerrainMesher.build(column, neighbors: after, materials: materials, blocks: cache)
                    let ready = ProcessInfo.processInfo.systemUptime
                    preview = try EditPreview.geometry(groups, before: before, after: after, materials: materials)
                    let end = ProcessInfo.processInfo.systemUptime
                    if index >= 5 {
                        columns.append((ready - start) * 1000)
                        previews.append((end - ready) * 1000)
                    }
                }
                return (packet, preview, columns, previews, Self.isOnMainThread())
            }.value
            let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            let terrain = try await renderer.prepareIsolation([result.0])
            let preview = try await renderer.preparePreview(result.1)
            let columns = result.2.sorted()
            let previews = result.3.sorted()
            rows.append([
                "case": name, "state_cells": 191, "context_columns": after.count, "source_reads": 0,
                "column_median_ms": columns[20], "column_p95_ms": columns[37], "column_samples_ms": result.2,
                "preview_median_ms": previews[20], "preview_p95_ms": previews[37], "preview_samples_ms": result.3,
                "on_main_thread": result.4, "render_block_stride": MemoryLayout<RenderBlock>.stride,
                "model_face_stride": MemoryLayout<ModelFace>.stride, "surface_face_stride": MemoryLayout<SurfaceFace>.stride,
                "terrain_quad_stride": MemoryLayout<TerrainQuad>.stride, "packet_bytes": result.0.byteCount,
                "packet_resident_bytes": result.0.residentByteCount, "preview_vertices": result.1.vertices.count,
                "preview_vertex_bytes": result.1.vertices.count * MemoryLayout<PreviewVertex>.stride,
                "terrain_gpu_bytes": terrain.byteCount, "preview_gpu_bytes": preview?.byteCount ?? 0,
            ])
            XCTAssertFalse(result.4)
            XCTAssertEqual(MemoryLayout<TerrainQuad>.stride, 20)
            XCTAssertLessThanOrEqual(MemoryLayout<ModelFace>.stride, 80)
            XCTAssertLessThanOrEqual(MemoryLayout<SurfaceFace>.stride, 448)
            await renderer.finish()
        }
        try JSONSerialization.data(withJSONObject: ["pid": ProcessInfo.processInfo.processIdentifier, "cases": rows], options: [.sortedKeys]).write(
            to: URL(fileURLWithPath: "/tmp/structura-model-lighting-cost.json"), options: .atomic)
    }

    nonisolated private static func isOnMainThread() -> Bool { Thread.isMainThread }
}
