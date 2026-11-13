import Foundation
import Meshing
import Synchronization
import WorldModel
import XCTest

final class PreviewCellMaskTests: XCTestCase {
    func testDenseSparseFlatAndLongMasksKeepDestinationAndSourceIndependent() throws {
        let origin = BlockPosition(x: -33, y: -17, z: -65)
        var results: [[String: Any]] = []
        for (name, size, step) in [
            ("one", SIMD3(1, 1, 1), 1), ("dense-16", SIMD3(repeating: 16), 1), ("dense-64", SIMD3(repeating: 64), 1),
            ("sparse-128", SIMD3(repeating: 128), 997), ("flat", SIMD3(256, 1, 256), 1), ("long", SIMD3(1, 1, 65_536), 1),
        ] {
            let count = size.x * size.y * size.z
            let points = stride(from: 0, to: count, by: step).map {
                origin + SIMD3($0 % size.x, $0 / (size.x * size.z), $0 / size.x % size.z)
            }
            let fixed = points.prefix(37).map { $0 + SIMD3(-50, 2, 33) }
            let source = PreviewGeometry.SourceMask(origin: origin + SIMD3(-50, 2, 33), blocks: fixed + fixed)
            let started = ProcessInfo.processInfo.systemUptime
            let mask = try PreviewCellMask(points + points.prefix(19), origin: origin, source: source)
            let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1000
            XCTAssertTrue(points.allSatisfy(mask.contains), name)
            XCTAssertTrue(fixed.allSatisfy(mask.containsSource), name)
            let missing = origin + SIMD3(-1, -1, -1)
            XCTAssertFalse(mask.contains(missing), name)
            XCTAssertFalse(mask.containsSource(missing), name)
            XCTAssertEqual(mask.slots.filter { $0.w != 0 }.count, points.count + fixed.count, name)
            XCTAssertGreaterThanOrEqual(mask.slots.count, (points.count + fixed.count) * 2, name)
            XCTAssertLessThan(mask.slots.count, (points.count + fixed.count) * 4, name)
            results.append([
                "name": name, "extent": [size.x, size.y, size.z], "destination_cells": points.count, "source_cells": fixed.count,
                "slots": mask.slots.count, "mask_bytes": mask.slots.count * MemoryLayout<SIMD4<Int32>>.stride, "build_ms": elapsed,
            ])
        }
        if let output = ProcessInfo.processInfo.environment["STRUCTURA_PREVIEW_AUDIT_OUTPUT"] {
            try JSONSerialization.data(
                withJSONObject: ["pid": ProcessInfo.processInfo.processIdentifier, "masks": results], options: [.prettyPrinted, .sortedKeys]
            )
            .write(to: URL(fileURLWithPath: output).appendingPathComponent("preview-mask-matrix.json"))
        }
    }

    func testEmptyAndOverlappingSourceMasksHaveSeparateMembership() throws {
        let empty = try PreviewCellMask([], origin: .zero)
        XCTAssertEqual(empty.slots.count, 1)
        XCTAssertFalse(empty.contains(.zero))
        XCTAssertFalse(empty.containsSource(.zero))
        let source = PreviewGeometry.SourceMask(origin: .init(x: -16, y: 15, z: 16), blocks: [.zero, .zero])
        let both = try PreviewCellMask([.zero, .zero], origin: .zero, source: source)
        XCTAssertTrue(both.contains(.zero))
        XCTAssertTrue(both.containsSource(.zero))
        let fixed = try PreviewCellMask([], origin: .zero, source: source)
        XCTAssertFalse(fixed.contains(.zero))
        XCTAssertTrue(fixed.containsSource(.zero))
    }

    func testCancellationInterruptsDeduplicationAndHashPopulation() {
        enum Stop: Error { case requested }
        let points = (0..<32_768).map { BlockPosition(x: $0 & 31, y: $0 >> 10, z: $0 >> 5 & 31) }
        for threshold in [1, 5, 13, 24] {
            let calls = Mutex(0)
            XCTAssertThrowsError(
                try PreviewCellMask(points, origin: .zero, source: .init(origin: .zero, blocks: points)) {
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
