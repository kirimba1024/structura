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
        let billboard = EntityBillboard(orientation: .init(mode: .center, yaw: 0, pitch: 0))
        let first = PreviewGeometry(
            vertices: Array(repeating: vertex(mode: RenderPreviewRemoved), count: 6), origin: origin, changedCells: 1,
            replacedBlocks: [origin], replacedEntities: [Data([1])], billboards: [billboard])
        var second = PreviewGeometry(
            vertices: Array(repeating: vertex(mode: RenderPreviewCommitted | RenderPreviewOverlay), count: 6), origin: .zero, changedCells: 2,
            replacedBlocks: [origin, .zero], replacedEntities: [Data([2])], remeshColumns: [.init(x: 0, z: 0)], billboards: [billboard])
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
        XCTAssertEqual(result.billboards.count, 2)
        let destination = try result.destinationOnly()
        XCTAssertEqual(destination.vertices.count, 6)
        XCTAssertEqual(destination.replacedBlocks, result.replacedBlocks)
        XCTAssertEqual(destination.replacedEntities, result.replacedEntities)
        for (index, value) in destination.vertices.enumerated() {
            XCTAssertEqual(value.position, .zero)
            XCTAssertEqual(destination.position(at: index), .zero)
            XCTAssertEqual(RenderPreviewBillboard(UInt32(value.texture.w)), 2)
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

    func testNestedDistantPartsKeepLocalPrecisionAndMotionPivotsThroughDestinationFiltering() throws {
        let source = BlockPosition(x: -29_999_983, y: 0, z: 29_999_979)
        let destination = BlockPosition(x: 29_999_979, y: 0, z: -29_999_983)
        let billboard = EntityBillboard(orientation: .init(mode: .center, yaw: 0, pitch: 0)).translated(.init(0.125, 0.25, 0.5))
        let local = (0..<6).map { index in
            PreviewVertex(
                position: .init(index.isMultiple(of: 2) ? 0.125 : 1.125, 0, 0, 0),
                texture: .init(0, 0, 0, Float(RenderPackPreviewReference(0, 1, 11))), color: .init(repeating: 1))
        }
        var inner = PreviewGeometry.Builder(origin: source)
        try inner.append(.init(vertices: Array(repeating: vertex(mode: RenderPreviewRemoved), count: 6), origin: source, changedCells: 1))
        try inner.append(.init(vertices: local, origin: destination, changedCells: 1, billboards: [billboard]))
        var outer = PreviewGeometry.Builder(origin: .zero)
        try outer.append(inner.geometry())
        let assembled = try outer.geometry()
        let filtered = try assembled.destinationOnly()
        XCTAssertEqual(filtered.vertices.count, 6)
        XCTAssertEqual(filtered.billboards, [billboard])
        XCTAssertEqual(filtered.faceOrigins, [.init(Int32(destination.x), 0, Int32(destination.z), 0)])
        let positions = filtered.vertices.indices.map { filtered.position(at: $0) }
        XCTAssertEqual(positions.map(\.x).max()! - positions.map(\.x).min()!, 1)
        XCTAssertEqual(positions[0].x, Double(destination.x) + 0.125)
        XCTAssertEqual(positions[0].z, Double(destination.z))
        XCTAssertEqual(filtered.vertices[0].position.x, 0.125)
        XCTAssertEqual(RenderPreviewBillboard(UInt32(filtered.vertices[0].texture.w)), 1)
    }

    func testInvalidFaceOriginsAndOverflowingAssemblyAreRejected() throws {
        let vertices = Array(repeating: vertex(mode: 0), count: 6)
        for origins: [SIMD4<Int32>] in [[.zero, .zero], [.init(0, 0, 0, 1)]] {
            let geometry = PreviewGeometry(vertices: vertices, origin: .zero, changedCells: 0, faceOrigins: origins)
            XCTAssertThrowsError(try geometry.destinationOnly())
            var builder = PreviewGeometry.Builder(origin: .zero)
            XCTAssertThrowsError(try builder.append(geometry))
        }
        var builder = PreviewGeometry.Builder(origin: .init(x: Int.min, y: 0, z: 0))
        XCTAssertThrowsError(try builder.append(.init(vertices: vertices, origin: .init(x: Int.max, y: 0, z: 0), changedCells: 0)))
        var second = PreviewGeometry.Builder(origin: .zero)
        XCTAssertThrowsError(
            try second.append(.init(vertices: vertices, origin: .init(x: 1, y: 0, z: 0), changedCells: 0, faceOrigins: [.init(Int32.max, 0, 0, 0)])))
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
