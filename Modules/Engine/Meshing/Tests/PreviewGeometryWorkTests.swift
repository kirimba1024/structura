import Foundation
import Meshing
import RenderStyle
import Synchronization
import WorldModel
import XCTest

final class PreviewGeometryWorkTests: XCTestCase {
    private enum Stop: Error { case requested }

    func testAssemblyKeepsPositionLightMotionModesAndUniqueSourceCells() throws {
        let origin = BlockPosition(x: -16, y: 15, z: 16)
        let motion = EntityPartMotion(pivot: .zero, axis: .init(0, 1, 0), amplitude: 0.4)
        let first = PreviewGeometry(
            vertices: Array(repeating: vertex(mode: RenderPreviewRemoved), count: 6), origin: origin, changedCells: 1,
            replacedBlocks: [origin], replacedEntities: [Data([1])], motions: [motion])
        var second = PreviewGeometry(
            vertices: Array(repeating: vertex(mode: RenderPreviewCommitted | RenderPreviewOverlay), count: 6), origin: .zero, changedCells: 2,
            replacedBlocks: [origin, .zero], replacedEntities: [Data([2])], remeshColumns: [.init(x: 0, z: 0)], motions: [motion])
        second.sourceMask = .init(origin: origin, blocks: [origin, .init(x: 1, y: 2, z: 3)])
        var builder = PreviewGeometry.Builder(origin: origin)
        try builder.append(first)
        try builder.append(second)
        let result = try builder.geometry()
        XCTAssertEqual(result.changedCells, 3)
        XCTAssertEqual(result.vertices.count, 12)
        XCTAssertEqual(result.replacedBlocks, [origin, .zero, .init(x: 1, y: 2, z: 3)])
        XCTAssertEqual(result.replacedEntities, [Data([1]), Data([2])])
        XCTAssertEqual(result.remeshColumns, [.init(x: 0, z: 0)])
        XCTAssertEqual(result.motions.count, 2)
        let destination = try result.destinationOnly()
        XCTAssertEqual(destination.vertices.count, 6)
        XCTAssertEqual(destination.replacedBlocks, result.replacedBlocks)
        XCTAssertEqual(destination.replacedEntities, result.replacedEntities)
        for value in destination.vertices {
            XCTAssertEqual(value.position, SIMD4<Float>(16, -15, -16, 0))
            XCTAssertEqual(RenderPreviewMotion(UInt32(value.texture.w)), 2)
            XCTAssertEqual(RenderPreviewLightSample(UInt32(value.texture.w)), 11)
            XCTAssertEqual(RenderPreviewMetadata(UInt32(value.texture.w)), RenderPreviewCommitted | RenderPreviewOverlay)
        }
        XCTAssertEqual(try second.destinationOnly().sourceMask?.blocks, second.sourceMask?.blocks)
    }

    func testLargeVertexAssemblyAndDestinationFilteringStopDuringTheirLoops() {
        let value = PreviewGeometry(
            vertices: Array(repeating: vertex(mode: 0), count: 6 * 32_768), origin: .zero, changedCells: 1)
        let operations: [(@Sendable () throws -> Void) throws -> Void] = [
            { _ = try value.destinationOnly(check: $0) },
            {
                var builder = PreviewGeometry.Builder(origin: .zero)
                try builder.append(value, check: $0)
            },
        ]
        for operation in operations {
            for threshold in [1, 5, 13] {
                let calls = Mutex(0)
                XCTAssertThrowsError(
                    try operation {
                        if calls.withLock({
                            $0 += 1
                            return $0 == threshold
                        }) {
                            throw Stop.requested
                        }
                    }
                ) { XCTAssertTrue($0 is Stop) }
                XCTAssertEqual(calls.withLock { $0 }, threshold)
            }
        }
    }

    func testLargeCellFinalizationCanStopDuringDeduplicationAndSort() throws {
        let points = (0..<65_536).map { index -> BlockPosition in
            let value = index * 4051 % 65_536
            return .init(x: value % 257 - 128, y: value / 257 % 17 - 8, z: value / 4369 - 4)
        }
        var builder = PreviewGeometry.Builder(origin: .zero)
        try builder.append(.init(vertices: [], origin: .zero, changedCells: points.count, replacedBlocks: points + points))
        for threshold in [1, 13, 64] {
            let calls = Mutex(0)
            XCTAssertThrowsError(
                try builder.geometry {
                    if calls.withLock({
                        $0 += 1
                        return $0 == threshold
                    }) {
                        throw Stop.requested
                    }
                }
            ) { XCTAssertTrue($0 is Stop) }
            XCTAssertEqual(calls.withLock { $0 }, threshold)
        }
        let result = try builder.geometry()
        XCTAssertEqual(result.replacedBlocks.count, points.count)
        XCTAssertTrue(
            zip(result.replacedBlocks, result.replacedBlocks.dropFirst()).allSatisfy { pair in
                (pair.0.x, pair.0.y, pair.0.z) < (pair.1.x, pair.1.y, pair.1.z)
            })
    }

    private func vertex(mode: UInt32) -> PreviewVertex {
        .init(position: .zero, texture: .init(0, 0, 0, Float(RenderPackPreviewReference(mode, 1, 11))), color: .init(repeating: 1))
    }
}
