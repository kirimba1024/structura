import Assets
import Foundation
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

final class SurfaceContextMeasurementsTests: XCTestCase {
    func testColumnAndPreviewPreparationCostForNativeFluidAndSavedLightContext() async throws {
        let result = try await Task.detached { try Self.capture() }.value
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        try encoder.encode(result).write(to: URL(fileURLWithPath: "/tmp/structura-surface-context-cost.json"), options: .atomic)
        XCTAssertGreaterThan(result.packetBytes, 0)
        XCTAssertGreaterThan(result.previewVertices, 0)
        XCTAssertEqual(result.terrainQuadStride, 20)
        XCTAssertFalse(result.onMainThread)
        print(
            "SURFACE_CONTEXT_COST column_ms=\(result.columnMedianMs)/\(result.columnP95Ms) preview_ms=\(result.previewMedianMs)/\(result.previewP95Ms)")
    }

    private static func capture() throws -> Report {
        let materials = try TestResources.java1211Materials()
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let ice = BlockState(name: "minecraft:ice", properties: [:])
        let point = BlockPosition(x: 8, y: 5, z: 8)
        let diagonal = point + SIMD3(1, 1, 1)
        var states: [BlockPosition: BlockState] = [:]
        for z in 0..<16 {
            for x in 0..<16 {
                states[.init(x: x, y: 0, z: z)] = stone
                if x == 0 || x == 15 || z == 0 || z == 15 {
                    for y in 1...5 { states[.init(x: x, y: y, z: z)] = x & 1 == 0 ? glass : ice }
                } else {
                    for y in 1...4 {
                        let level = y == 4 && x % 5 == 0 ? "8" : z % 3 == 0 ? "5" : "0"
                        states[.init(x: x, y: y, z: z)] = BlockState(name: "minecraft:water", properties: ["level": level])
                    }
                }
            }
        }
        states[point] = stone
        let before = MeshColumnsFixture.columns(states, around: point) { $0 == diagonal ? 0 : 0xf0 }
        let added = BlockState(name: "minecraft:birch_log", properties: ["axis": "y"])
        states[diagonal] = added
        let after = MeshColumnsFixture.replacingBlocks(states, in: before)
        let column = try XCTUnwrap(after[point.column])
        let edit = RegionEdit(selection: BlockSelection(diagonal, diagonal), state: added)
        let groups = try EditPreview.groups([edit])
        let coldStart = ProcessInfo.processInfo.systemUptime
        let cold = TerrainMesher.build(column, neighbors: after, materials: materials)
        let coldTime = (ProcessInfo.processInfo.systemUptime - coldStart) * 1000
        let cache = RenderBlockCache(materials: materials)
        var columnTimes: [Double] = []
        var previewTimes: [Double] = []
        var packet = cold
        var preview = PreviewGeometry(vertices: [], origin: point, changedCells: 0)
        for index in 0..<45 {
            let start = ProcessInfo.processInfo.systemUptime
            packet = TerrainMesher.build(column, neighbors: after, materials: materials, blocks: cache)
            let ready = ProcessInfo.processInfo.systemUptime
            preview = try EditPreview.geometry(groups, before: before, after: after, materials: materials)
            let end = ProcessInfo.processInfo.systemUptime
            if index >= 5 {
                columnTimes.append((ready - start) * 1000)
                previewTimes.append((end - ready) * 1000)
            }
        }
        let columns = columnTimes.sorted()
        let previews = previewTimes.sorted()
        let materialsHash = materials.fingerprint.map { String(format: "%02x", $0) }.joined()
        return Report(
            processId: Int(ProcessInfo.processInfo.processIdentifier), onMainThread: Thread.isMainThread,
            caseId: "native-fluid-room-and-diagonal-gradient-16x8", materialsSha256: materialsHash,
            stateCells: states.count, contextColumns: after.count, coldColumnMs: coldTime,
            columnMedianMs: columns[columns.count / 2], columnP95Ms: columns[Int(Double(columns.count - 1) * 0.95)],
            previewMedianMs: previews[previews.count / 2], previewP95Ms: previews[Int(Double(previews.count - 1) * 0.95)],
            columnSamplesMs: columnTimes, previewSamplesMs: previewTimes,
            terrainQuadStride: MemoryLayout<TerrainQuad>.stride, renderBlockStride: MemoryLayout<RenderBlock>.stride,
            packetBytes: packet.byteCount, packetResidentBytes: packet.residentByteCount,
            previewVertices: preview.vertices.count, previewVertexBytes: preview.vertices.count * MemoryLayout<PreviewVertex>.stride,
            previewResidentVertexBytes: preview.vertices.capacity * MemoryLayout<PreviewVertex>.stride,
            previewMaskCells: preview.replacedBlocks.count)
    }

    private struct Report: Codable, Sendable {
        let processId: Int
        let onMainThread: Bool
        let caseId: String
        let materialsSha256: String
        let stateCells: Int
        let contextColumns: Int
        let coldColumnMs: Double
        let columnMedianMs: Double
        let columnP95Ms: Double
        let previewMedianMs: Double
        let previewP95Ms: Double
        let columnSamplesMs: [Double]
        let previewSamplesMs: [Double]
        let terrainQuadStride: Int
        let renderBlockStride: Int
        let packetBytes: Int
        let packetResidentBytes: Int
        let previewVertices: Int
        let previewVertexBytes: Int
        let previewResidentVertexBytes: Int
        let previewMaskCells: Int
    }
}
