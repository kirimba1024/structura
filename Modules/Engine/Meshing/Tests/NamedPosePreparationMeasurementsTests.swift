import Assets
import Darwin
import Foundation
import TestSupport
import WorldModel
import XCTest

@testable import Meshing

final class NamedPosePreparationMeasurementsTests: XCTestCase {
    func testMeasureStaticColumnPreparation() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["STRUCTURA_NAMED_POSE_MEASUREMENTS"] else { throw XCTSkip("Explicit Release measurement") }
        let materials = try TestResources.java1211Materials()
        let mesher = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials)
        var measurements: [[String: Any]] = []
        for kind in ["cow", "cow-other", "cow-named", "zombie", "zombie-named"] {
            let entities = try (0..<64).map { index in
                let name = String(kind.split(separator: "-")[0])
                let named = kind.hasSuffix("-named")
                var fields: [String: NBT] = [
                    "id": .string("minecraft:" + name), "UUID": .ints([1, 2, 3, Int32(index)]),
                    "Pos": .list(type: 6, [.double(Double(index % 8) + 0.5), .double(0), .double(Double(index / 8) + 0.5)]),
                ]
                if named {
                    fields["CustomName"] = .string("{\"text\":\"Dinnerbone\"}")
                } else if kind.hasSuffix("-other") {
                    fields["CustomName"] = .string("\"Normal\"")
                }
                return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
            }
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            var result = try mesher.attach(to: empty, column: column)
            result = try mesher.attach(to: empty, column: column)
            var samples: [Double] = []
            var checksum: UInt64 = 0
            for _ in 0..<7 {
                let start = ProcessInfo.processInfo.systemUptime
                for _ in 0..<8 {
                    result = try mesher.attach(to: empty, column: column)
                    checksum &+= UInt64(result.objects.first?.points.first?.x.bitPattern ?? 0)
                }
                samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000 / 8)
            }
            XCTAssertTrue(result.issues.isEmpty)
            XCTAssertTrue(result.billboards.isEmpty)
            XCTAssertEqual(result.objects.count, 64 * (kind.hasPrefix("cow") ? 54 : 42))
            measurements.append([
                "kind": kind, "entities": entities.count, "preparation_ms": samples,
                "quads": result.objects.count, "quad_bytes": result.objects.count * MemoryLayout<ObjectQuad>.stride,
                "billboard_bytes": result.billboards.count * MemoryLayout<EntityBillboard>.stride, "checksum": checksum,
            ])
        }
        var usage = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &usage), 0)
        let report: [String: Any] = [
            "variant": environment["STRUCTURA_NAMED_POSE_VARIANT"] ?? "unspecified", "measurements": measurements,
            "process_peak_rss_bytes_including_materials": usage.ru_maxrss,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: output))
    }
}
