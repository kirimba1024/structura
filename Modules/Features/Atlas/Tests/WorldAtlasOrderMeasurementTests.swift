import Atlas
import AtlasCore
import CryptoKit
import Darwin
import Foundation
import XCTest

final class WorldAtlasOrderMeasurementTests: XCTestCase {
    func testViewPrioritySelection() throws {
        guard let mode = ProcessInfo.processInfo.environment["STRUCTURA_ATLAS_ORDER_MEASURE"] else {
            throw XCTSkip("Set STRUCTURA_ATLAS_ORDER_MEASURE for explicit measurements")
        }
        let count = Int(ProcessInfo.processInfo.environment["STRUCTURA_ATLAS_ORDER_COUNT"] ?? "256") ?? -1
        guard ["legacy", "cached"].contains(mode), [0, 256].contains(count) else { return XCTFail("Invalid measurement input") }
        let keys = try (0..<count).map { try AtlasTileKey(x: $0 % 16 - 8, z: $0 / 16 - 8, level: 2, side: 256) }
        let demand = WorldAtlasDemandSource()
        try demand.update(.init(viewport: .init(center: .init(512, 512), blocksPerPoint: 4), size: .init(800, 600), displayScale: 2))
        var before = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
        let start = DispatchTime.now().uptimeNanoseconds
        var selected: [Int] = []
        if mode == "legacy" {
            var pending = Set(keys.indices)
            while !pending.isEmpty {
                let index = pending.min {
                    let first = demand.current!.priority(keys[$0])
                    let second = demand.current!.priority(keys[$1])
                    return first == second ? keys[$0] < keys[$1] : first < second
                }!
                selected.append(index)
                pending.remove(index)
            }
        } else {
            var order = AtlasTileOrder(keys: keys, assigned: Array(keys.indices))
            while true {
                let snapshot = demand.snapshot
                let priority = AtlasPriority(revision: snapshot.revision) { snapshot.value!.priority($0) }
                guard let index = order.next(priority) else { break }
                selected.append(index)
                order.remove(index)
            }
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        var after = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
        XCTAssertEqual(selected.sorted(), Array(keys.indices))
        let output = selected.map { Int64($0).littleEndian }.withUnsafeBytes { Data($0) }
        let cpu =
            Double(after.ru_utime.tv_sec - before.ru_utime.tv_sec + after.ru_stime.tv_sec - before.ru_stime.tv_sec)
            + Double(after.ru_utime.tv_usec - before.ru_utime.tv_usec + after.ru_stime.tv_usec - before.ru_stime.tv_usec) / 1e6
        let result: [String: Any] = [
            "mode": mode, "tiles": count, "wall_ms": elapsed, "cpu_ms": cpu * 1000,
            "peak_rss_bytes": after.ru_maxrss, "output_sha256": SHA256.hash(data: output).map { String(format: "%02x", $0) }.joined(),
            "pid": ProcessInfo.processInfo.processIdentifier,
        ]
        print("ATLAS_ORDER_MEASUREMENT " + String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
    }
}
