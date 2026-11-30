import Foundation
import Meshing
import Metal
import WorldModel
import XCTest

@testable import Rendering

final class PreviewPlacementReuseTests: XCTestCase {
    func testMovingResizingAndChangingTheMaskUseTheCurrentPlacementAndReleaseTheResource() throws {
        let owner = EditorSceneResources()
        weak var mask: (any MTLBuffer)?
        try autoreleasepool {
            var ready: PreparedPreview? = try resource(owner)
            mask = owner.preview(ready)?.mask.buffer
            for (position, size, masksTerrain) in [
                (BlockPosition(x: -17, y: 15, z: 16), SIMD3(16, 1, 16), true),
                (BlockPosition(x: 15, y: -17, z: -16), SIMD3(64, 16, 64), true),
                (BlockPosition(x: 15, y: -17, z: -16), SIMD3(1, 1, 1), true),
                (BlockPosition(x: 15, y: -17, z: -16), SIMD3(1, 1, 1), false),
            ] {
                let placed = try XCTUnwrap(ready).placed(at: position, size: size, masksTerrain: masksTerrain)
                for _ in 0..<3 {
                    let result = try XCTUnwrap(owner.preview(placed))
                    let bounds = BlockSelection(position, position + (size &- SIMD3(repeating: 1)))
                    XCTAssertEqual(result.origin, position)
                    XCTAssertEqual(result.bounds, [bounds])
                    XCTAssertEqual(result.maskedColumns, masksTerrain ? Set(bounds.columns) : [])
                    XCTAssertEqual(result.mask.count > 0, masksTerrain)
                    XCTAssertEqual(result.mask.origin, position)
                    XCTAssertTrue(result.mask.buffer === mask)
                }
            }
            let reset = try XCTUnwrap(ready).placed(at: .zero, size: SIMD3(repeating: 1))
            XCTAssertEqual(owner.preview(reset)?.bounds, [BlockSelection(.zero, .zero)])
            XCTAssertNotNil(mask)
            ready = nil
        }
        _ = owner.preview(nil)
        XCTAssertNil(mask)
    }

    func testStationaryResolutionReusesTheLastPlacementAtDifferentSizes() throws {
        let owner = EditorSceneResources()
        let ready = try resource(owner)
        let original = try XCTUnwrap(owner.preview(ready))
        var rows: [[String: Any]] = []
        for size in [SIMD3(repeating: 1), SIMD3(repeating: 16), SIMD3(repeating: 64), SIMD3(256, 1, 256), SIMD3(1, 1, 65_536)] {
            let position = BlockPosition(x: -17, y: 15, z: 16)
            let moved = ready.placed(at: position, size: size)
            let body = RenderPlacementBody(original, size: size)
            let reference = body.placed(at: position)
            let first = try XCTUnwrap(owner.preview(moved))
            XCTAssertEqual(first.bounds, reference.bounds)
            XCTAssertEqual(first.maskedColumns, reference.maskedColumns)
            var samples = [[Double](), [Double]()]
            var observed = [0, 0]
            for index in 0..<27 {
                for mode in index % 2 == 0 ? [0, 1] : [1, 0] {
                    let start = ProcessInfo.processInfo.systemUptime
                    let result = mode == 0 ? body.placed(at: position) : try XCTUnwrap(owner.preview(moved))
                    let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
                    observed[mode] += result.maskedColumns.count
                    XCTAssertTrue(result.mask.buffer === original.mask.buffer)
                    if index >= 3 { samples[mode].append(elapsed) }
                }
            }
            XCTAssertEqual(observed[0], observed[1])
            func distribution(_ values: [Double]) -> [String: Double] {
                let sorted = values.sorted()
                return ["p50_ms": sorted[sorted.count / 2], "p95_ms": sorted[Int(Double(sorted.count - 1) * 0.95)], "maximum_ms": sorted.last!]
            }
            rows.append([
                "extent": [size.x, size.y, size.z], "columns": reference.maskedColumns.count, "samples_per_mode": 24,
                "uncached_placement": distribution(samples[0]), "stationary_resolution": distribution(samples[1]),
            ])
        }
        if let output = ProcessInfo.processInfo.environment["STRUCTURA_PREVIEW_AUDIT_OUTPUT"] {
            let report: [String: Any] = [
                "pid": ProcessInfo.processInfo.processIdentifier,
                "scope": "Interleaved Debug CPU placement resolution, one resource and one cached pose; not full frame time or live input-to-present",
                "cases": rows,
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: output).appendingPathComponent("preview-placement-resolution.json"))
        }
    }

    private func resource(_ owner: EditorSceneResources) throws -> PreparedPreview {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let mask = try XCTUnwrap(device.makeBuffer(length: MemoryLayout<SIMD4<Int32>>.stride, options: .storageModeShared))
        mask.contents().initializeMemory(as: UInt8.self, repeating: 0, count: mask.length)
        return owner.store(
            RenderPreview(geometry: nil, overlays: nil, origin: .zero, entities: [], maskedColumns: [], mask: (mask, 1, .zero)))
    }
}
