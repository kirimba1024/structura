import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class DragonFlapTests: XCTestCase {
    private struct Native: Decodable {
        struct Sample: Decodable {
            let phase: Int
            let flap: Float
            let centers: [[Float]]
        }
        let version: String
        let samples: [Sample]
    }

    func testAllNativeDragonFacesMatchStaticAndAnimatedPoses() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeDragonFlap", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.samples.count, 28)
        let materials = try TestResources.java1211Materials()
        let root = try XCTUnwrap(materials.objects?.parts["ENDER_DRAGON"])
        for sample in native.samples {
            let still = try XCTUnwrap(DragonModel.geometry(root, phase: sample.phase, animate: true))
            let posed = try XCTUnwrap(DragonModel.geometry(root, phase: sample.phase, flap: sample.flap))
            XCTAssertEqual(still.count, 390)
            XCTAssertEqual(posed.count, 390)
            let seconds = Double(sample.flap) * DragonModel.period(phase: sample.phase)
            var actual: [SIMD3<Float>] = []
            var animated: [SIMD3<Float>] = []
            for (rest, face) in zip(still, posed) {
                let motion = try XCTUnwrap(rest.motion)
                XCTAssertTrue(motion.valid)
                XCTAssertTrue(motion.hasIdleAnimation)
                XCTAssertEqual(EntityMotion.sample(motion, at: 999, clip: .still), .identity)
                let transform = EntityMotion.sample(motion, at: 999, clipTime: seconds)
                var center = SIMD3<Float>.zero
                var moved = SIMD3<Float>.zero
                for (vertex, point) in zip(rest.vertices, face.vertices) {
                    center += SIMD3(point[0], point[1], point[2]) / 4
                    moved += transform.point(SIMD3(vertex[0], vertex[1], vertex[2])) / 4
                }
                actual.append(center)
                animated.append(moved)
            }
            for expected in sample.centers {
                let point = SIMD3(expected[0], expected[1], expected[2])
                let staticError = actual.map { simd_distance($0, point) }.min() ?? .infinity
                let animatedError = animated.map { simd_distance($0, point) }.min() ?? .infinity
                XCTAssertLessThan(staticError, 0.0002, "phase \(sample.phase), flap \(sample.flap), \(point)")
                XCTAssertLessThan(animatedError, 0.0002, "animated phase \(sample.phase), flap \(sample.flap), \(point)")
            }
        }
    }

    func testDragonClipIsExplicitAndKeepsSavedDataAndTheWorldStatic() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for phase in [0, 5, 6, 7] {
            let data: NBT = .compound([
                "id": .string("minecraft:ender_dragon"), "DragonPhase": .int(Int32(phase)),
                "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Foreign": .long(9_007_199_254_740_993),
            ])
            let entity = WorldEntity(id: "minecraft:ender_dragon", position: .zero, yaw: 0, data: data)
            XCTAssertEqual(EntityAnimationClips.available(entity, models: models), [.still, .idle])
            XCTAssertTrue(EntityAnimationClips.approximate(.idle, entity: entity))
            XCTAssertNotNil(EntityAnimationClips.approximationNote(entity: entity))
            XCTAssertEqual(EntityAnimationClips.duration(.idle, entity: entity, models: models), phase == 0 ? 0.25 : 0.5)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            let packet = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column)
            XCTAssertTrue(packet.motions.isEmpty)
            XCTAssertEqual(packet.objects.count, 390)
            let animated = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column, animate: true)
            XCTAssertFalse(animated.motions.isEmpty)
            XCTAssertEqual(entity.data, data)
        }
    }

    func testInvalidDragonProgramsAndNonfiniteFlapAreRejected() throws {
        let materials = try TestResources.java1211Materials()
        let root = try XCTUnwrap(materials.objects?.parts["ENDER_DRAGON"])
        XCTAssertNil(DragonModel.assembly(root, phase: 0, flap: .infinity))
        for part in [EntityPartMotion.DragonPart.neck(-1), .neck(5), .tail(12), .leg(hind: false, segment: 3)] {
            let motion = EntityPartMotion(joints: [
                .init(parent: matrix_identity_float4x4, rest: [0, 0, 0, 0, 0, 0, 1, 1, 1], channels: [], program: .dragon(part, sitting: false))
            ])
            XCTAssertFalse(motion.valid)
        }
    }
}
