import Darwin
import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

final class PlantSupportMeasurementsTests: XCTestCase {
    func testMeasure256SoilChangesWithAndWithoutPlants() throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_PLANT_SUPPORT_COST_OUTPUT"] else {
            throw XCTSkip("Explicit Release plant support measurement")
        }
        let address = ColumnAddress(x: 0, z: 0)
        var mask = Data(repeating: 0, count: 512)
        for index in 3840..<4096 { mask[index >> 3] |= 1 << (index & 7) }
        var reports: [[String: Any]] = []
        for plants in [false, true] {
            let section = SectionPage(
                y: 1, palette: [.air, try BlockCatalog.resolve("wheat")],
                indices: (0..<4096).map { plants && $0 < 256 ? 1 : 0 })
            let source = ChunkColumn(address: address, dataVersion: 3955, sections: [1: section], sourceBytes: 0, fingerprint: 0)
            var samples: [Double] = []
            for iteration in 0..<14 {
                let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                let result = try HorizontalConnections.corrections(
                    in: [address: source], before: [:], changed: [address: [0: mask]], edits: [], bounds: nil)
                let ms = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000
                if iteration >= 2 { samples.append(ms) }
                XCTAssertEqual(result.edits.reduce(0) { $0 + ($1.cells?.count ?? 0) }, plants ? 256 : 0)
            }
            let sorted = samples.sorted()
            let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
            XCTAssertLessThanOrEqual(p95, plants ? 10 : 2)
            reports.append(["plants": plants, "soil_changes": 256, "cpu_ms": samples, "p95_cpu_ms": p95, "budget_ms": plants ? 10 : 2])
        }
        try JSONSerialization.data(withJSONObject: ["profiles": reports, "world_io": false], options: [.prettyPrinted, .sortedKeys]).write(
            to: URL(fileURLWithPath: path))
    }
}
