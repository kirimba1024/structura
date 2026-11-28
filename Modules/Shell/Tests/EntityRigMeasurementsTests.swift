import Assets
import CryptoKit
import Darwin
import Foundation
import Meshing
import Metal
import Streaming
import TestSupport
import WorldModel
import XCTest

@testable import Rendering

@MainActor final class EntityRigMeasurementsTests: XCTestCase {
    func testMeasureSixtyFourZombiePoseBuffersAndPacketCosts() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_ENTITY_RIG_MEASUREMENTS"] else {
            throw XCTSkip("Explicit Release measurement for AN2")
        }
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let entities = (0..<64).map { index in
            let position = SIMD3<Double>(Double(index % 8) * 1.8 + 0.7, 0, Double(index / 8) * 1.8 + 0.7)
            let data = NBT.compound([
                "id": .string("minecraft:zombie"), "UUID": .ints([1, 2, 3, Int32(index)]),
                "Pos": .list(type: 6, [.double(position.x), .double(position.y), .double(position.z)]),
                "Rotation": .list(type: 5, [.float(0), .float(0)]), "Foreign": .long(9_007_199_254_740_993),
            ])
            return WorldEntity(id: "minecraft:zombie", position: position, yaw: 0, data: data)
        }
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let mesher = ObjectMesher(library: library, materials: materials)
        let stationary = try mesher.attach(to: empty, column: column)
        let animated = try mesher.attach(to: empty, column: column, animate: true)
        let reopened = try mesher.attach(to: empty, column: column, animate: true)
        XCTAssertEqual(stationary.entityRanges.count, 64)
        XCTAssertTrue(stationary.motions.isEmpty)
        XCTAssertFalse(animated.motions.isEmpty)
        XCTAssertEqual(animated.entityRanges.count, 64)
        XCTAssertEqual(animated.objects.count, stationary.objects.count)
        XCTAssertEqual(animated.motions, reopened.motions)
        XCTAssertEqual(Set(animated.motions.map(\.phaseTicks)).count, 64)
        let cached = try XCTUnwrap(TerrainPacketCodec.encode(stationary))
        let restored = try TerrainPacketCodec.decode(
            cached, address: column.address, layerCount: materials.textures.count, modelCount: materials.models?.quads.count ?? 0)
        XCTAssertEqual(restored.objects.map(\.points), stationary.objects.map(\.points))
        XCTAssertEqual(restored.entityRanges, stationary.entityRanges)
        XCTAssertTrue(restored.motions.isEmpty)
        var previous = cached.dropLast(32)
        previous.replaceSubrange(0..<4, with: Data("STQ6".utf8))
        previous.append(contentsOf: SHA256.hash(data: previous))
        XCTAssertThrowsError(try TerrainPacketCodec.decode(previous, address: column.address, layerCount: materials.textures.count))
        XCTAssertNil(try TerrainPacketCodec.encode(animated))
        let buffers = try XCTUnwrap(EntityMotionBuffers.prepare(animated.motions, slots: 3, device: device))
        var profiles: [[String: Any]] = []
        for enabled in [false, true] {
            var samples: [Double] = []
            var checksum: Float = 0
            for frame in 0..<36 {
                let started = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                buffers.sample(slot: frame % 3, at: 10_000 + Double(frame) / 60, enabled: enabled)
                let milliseconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - started) / 1_000_000
                if frame >= 4 { samples.append(milliseconds) }
                checksum += buffers.transforms(slot: frame % 3)[frame % animated.motions.count].x.w
            }
            profiles.append(["mode": enabled ? "idle" : "paused", "thread_cpu_ms": samples, "checksum": checksum])
        }
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let stationaryIsolation = try await renderer.prepareIsolation([stationary])
        let animatedIsolation = try await renderer.prepareIsolation([animated])
        XCTAssertFalse(stationaryIsolation.hasAnimatedEntities)
        XCTAssertTrue(animatedIsolation.hasAnimatedEntities)
        XCTAssertGreaterThan(animatedIsolation.byteCount, stationaryIsolation.byteCount)
        await renderer.finish()
        XCTAssertEqual(column.entities.map(\.data), entities.map(\.data))
        let report: [String: Any] = [
            "creatures": 64, "moving_parts": animated.motions.count, "profiles": profiles,
            "stationary_packet_bytes": stationary.byteCount, "animated_packet_bytes": animated.byteCount,
            "stationary_encoded_bytes": cached.count, "animated_packet_cache_supported": false,
            "previous_cache_format_rejected": true,
            "motion_definition_bytes": animated.motions.reduce(0) { $0 + $1.byteCount },
            "matrix_bytes_per_frame": animated.motions.count * MemoryLayout<EntityPartTransform>.stride,
            "three_matrix_buffers_allocated_bytes": buffers.gpuBytes,
            "stationary_isolation_bytes": stationaryIsolation.byteCount, "animated_isolation_bytes": animatedIsolation.byteCount,
            "geometry_rebuilt_per_frame": false, "uuid_phase_count": 64, "source_data_unchanged": true,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: path))
    }
}
