import Diagnostics
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class AlgorithmMeasurementsTests: XCTestCase {
    func testEvictionAndDenseLightCoveragePairedMeasurements() throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_ALGORITHM_MEASUREMENTS"] == "1" else { throw XCTSkip("Enable optional algorithm measurements") }
        var eviction: [[String: Any]] = []
        for count in [3209, 32768] {
            let steps = 1000
            var scanned = Dictionary(uniqueKeysWithValues: (0..<count).map { ($0, $0) })
            let began = ProcessInfo.processInfo.systemUptime
            for key in count..<(count + steps) {
                let oldest = scanned.min { $0.value < $1.value }!.key
                scanned[oldest] = nil
                scanned[key] = key
            }
            let scanMS = (ProcessInfo.processInfo.systemUptime - began) * 1000
            var order = RecencyOrder<Int>()
            for key in 0..<count { order.touch(key) }
            let started = ProcessInfo.processInfo.systemUptime
            for key in count..<(count + steps) {
                order.remove(order.oldest!)
                order.touch(key)
            }
            let orderedMS = (ProcessInfo.processInfo.systemUptime - started) * 1000
            XCTAssertEqual(order.oldest, scanned.values.min())
            eviction.append(["entries": count, "evictions": steps, "scan_ms": scanMS, "ordered_ms": orderedMS])
        }
        let size = SIMD3(32, 32, 32)
        let count = size.x * size.y * size.z
        let radius = StructureAnalysis.lightRadius
        let features = (0..<count).map { $0 % 8 == 0 }
        let air = features.map { !$0 }
        let started = ProcessInfo.processInfo.systemUptime
        var covered = [Bool](repeating: false, count: count)
        for light in features.indices where features[light] {
            let p = SIMD3(light % size.x, light / (size.x * size.z), light / size.x % size.z)
            for y in max(0, p.y - radius)...min(size.y - 1, p.y + radius) {
                for z in max(0, p.z - radius)...min(size.z - 1, p.z + radius) {
                    for x in max(0, p.x - radius)...min(size.x - 1, p.x + radius)
                    where
                        (x - p.x) * (x - p.x) + (y - p.y) * (y - p.y) + (z - p.z) * (z - p.z) <= radius * radius
                    {
                        let index = x + z * size.x + y * size.x * size.z
                        if air[index] { covered[index] = true }
                    }
                }
            }
        }
        let spheresMS = (ProcessInfo.processInfo.systemUptime - started) * 1000
        let began = ProcessInfo.processInfo.systemUptime
        let actual = try LightCoverage.measure(features, air: air, size: size, radius: radius)
        let distanceMS = (ProcessInfo.processInfo.systemUptime - began) * 1000
        XCTAssertEqual(actual.covered, covered.filter { $0 }.count)
        let report: [String: Any] = [
            "scope": "One paired synthetic CPU sample; eviction order only and exact radius-seven light coverage; no world I/O, GPU or presentation",
            "eviction": eviction,
            "lights": [
                "size": [size.x, size.y, size.z], "sources": actual.lights, "covered_air": actual.covered,
                "spheres_ms": spheresMS, "distance_ms": distanceMS,
            ], "process_memory": ProcessMemory.read()?.fields ?? [:],
        ]
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: "/tmp/structura-algorithm-audit-\(configuration).json"))
    }
}
