import Darwin
import Formats
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class EntityRecordMeasurementsTests: XCTestCase {
    func testOptionalNativeStructureSave() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["STRUCTURA_ENTITY_RECORD_OUTPUT"] else { throw XCTSkip("Enable optional entity record measurements") }
        let count = Int(environment["STRUCTURA_ENTITY_RECORD_COUNT"] ?? "1000") ?? 1000
        let samples = Int(environment["STRUCTURA_ENTITY_RECORD_SAMPLES"] ?? "3") ?? 3
        let scenarios = environment["STRUCTURA_ENTITY_RECORD_SCENARIOS"]?.split(separator: ",").map(String.init) ?? ["unchanged", "reversed", "moved", "small"]
        let directory = URL(fileURLWithPath: output).appendingPathComponent("\(ProcessInfo.processInfo.processIdentifier)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var reports: [[String: Any]] = []
        for scenario in scenarios {
            let size = scenario == "small" ? 1 : count
            let entities = (0..<size).map { index in
                NBT.compound([
                    "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, Int32(index + 1)]),
                    "Pos": .list(type: 6, [.double(Double(index) + 0.5), .double(0), .double(0.5)]),
                ])
            }
            var clipboard = BlockClipboard(
                dataVersion: 3955, size: SIMD3(size + 2, 1, 1), palette: [.air], indices: Array(repeating: 0, count: size + 2), objects: [], entities: entities)
            var original = try StructureFormat.root(clipboard, spongeVersion: nil)
            if case .compound(var fields) = original {
                fields["entities"] = .list(
                    type: 10,
                    original["entities"]!.items.enumerated().map { index, value in
                        guard case .compound(var wrapper) = value else { return value }
                        wrapper["test:tag"] = .long(Int64(index) + 9_007_199_254_740_993)
                        wrapper["test:empty"] = .list(type: 4, [])
                        return .compound(wrapper)
                    })
                original = .compound(fields)
            }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temporary) }
            let input = temporary.appendingPathComponent("original.nbt")
            let target = temporary.appendingPathComponent("saved.nbt")
            try StructureFormat.writeRoot(original, to: input)
            let before = try Data(contentsOf: input)
            let source = try StructureSource(file: input)
            if scenario == "reversed" { clipboard.entities?.reverse() }
            if scenario == "moved" { clipboard.entities = try EntityTree.translated(entities, by: SIMD3(1, 0, 0)) }
            let generated = try StructureFormat.root(clipboard, spongeVersion: nil)
            var operations: [String: [[String: Double]]] = [:]
            for _ in 0..<samples {
                var cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                var wall = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
                let result = try JavaEntityRecords.preserving(generated, from: original, offset: .zero)
                operations["matching", default: []].append([
                    "cpu_ms": Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu) / 1e6,
                    "wall_ms": Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - wall) / 1e6,
                ])
                XCTAssertEqual(result["entities"]?.items.count, size)
                cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                wall = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
                try source.export(clipboard, to: target)
                operations["save", default: []].append([
                    "cpu_ms": Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu) / 1e6,
                    "wall_ms": Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - wall) / 1e6,
                ])
            }
            let restored = try StructureFormat.decode(Data(contentsOf: target), format: .nbt)
            for wrapper in restored["entities"]!.items {
                let id = Int(try XCTUnwrap(wrapper["nbt"].flatMap(EntityIdentity.init)?.words.last))
                XCTAssertEqual(wrapper["test:tag"], .long(Int64(id - 1) + 9_007_199_254_740_993))
                XCTAssertEqual(wrapper["test:empty"], .list(type: 4, []))
            }
            XCTAssertEqual(try Data(contentsOf: input), before)
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            reports.append([
                "scenario": scenario, "count": size, "operations": operations, "output_bytes": try Data(contentsOf: target).count,
                "peak_rss_bytes": usage.ru_maxrss,
            ])
        }
        let report: [String: Any] = ["pid": ProcessInfo.processInfo.processIdentifier, "scenarios": reports]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
            to: directory.appendingPathComponent("measurements.json"))
    }
}
