import Assets
import Darwin
import Foundation
import TestSupport
import WorldModel
import XCTest

@testable import Meshing

final class EntityIdleMeasurementsTests: XCTestCase {
    func testMeasure256VisibleCreaturesWithoutRebuildingGeometry() throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_ENTITY_IDLE_MEASUREMENTS"] else {
            throw XCTSkip("Explicit Release animation measurement")
        }
        let library = try XCTUnwrap(TestResources.java1211Materials().objects)
        var reports: [[String: Any]] = []
        for (kind, pose) in [("zombie", ""), ("blaze", ""), ("ghast", ""), ("salmon", ""), ("fox", "Sleeping"), ("fox", "Crouching")] {
            let root = try XCTUnwrap(library.parts[try XCTUnwrap(library.creatures[kind]).layer])
            var motions: [EntityPartMotion] = []
            for index in 0..<256 {
                var fields: [String: NBT] = ["id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, Int32(index)])]
                if !pose.isEmpty { fields[pose] = .byte(1) }
                let data = NBT.compound(fields)
                let faces = ArticulatedModel.geometry(root, data: data, animate: true)
                motions.append(contentsOf: Set(faces.compactMap(\.motion)))
            }
            var matrices = [EntityPartTransform](repeating: .identity, count: motions.count)
            var samples: [Double] = []
            var checksum: Float = 0
            matrices.withUnsafeMutableBufferPointer { output in
                for frame in 0..<36 {
                    let started = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                    EntityMotion.sample(motions, at: Double(frame) / 60, into: output)
                    let milliseconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - started) / 1_000_000
                    if frame >= 4 { samples.append(milliseconds) }
                    checksum += output[frame % output.count].x.w
                }
            }
            reports.append([
                "kind": kind, "saved_pose": pose, "creatures": 256, "moving_parts": motions.count, "cpu_ms": samples,
                "definitions_bytes": motions.reduce(0) { $0 + $1.byteCount },
                "upload_bytes_per_frame": matrices.count * MemoryLayout<EntityPartTransform>.stride,
                "three_frame_buffers_bytes": 3 * matrices.count * MemoryLayout<EntityPartTransform>.stride, "checksum": checksum,
            ])
        }
        try JSONSerialization.data(withJSONObject: ["profiles": reports, "geometry_rebuilt_per_frame": false], options: [.prettyPrinted, .sortedKeys]).write(
            to: URL(fileURLWithPath: path))
    }
}
