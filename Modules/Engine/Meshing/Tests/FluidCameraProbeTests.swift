import WorldModel
import XCTest
import simd

@testable import Meshing

final class FluidCameraProbeTests: XCTestCase {
    func testNativeProbePlaneHasCenterAndFourCornersInTheCameraBasis() {
        let eye = SIMD3<Double>(0.5, 0.4, 0.98)
        let camera = CameraSnapshot(position: eye, forward: SIMD3(0, 0, 1), aspect: 2, inputAt: nil)
        let probes = FluidImmersion.probes(camera)
        XCTAssertEqual(probes.count, 6)
        XCTAssertEqual(probes.map(\.kind), [1, 2, 2, 2, 2, 2])
        XCTAssertEqual(probes[0].position, eye)
        XCTAssertEqual(probes[1].position.z, 1.03, accuracy: 0.000001)
        let height = 0.05 * Double(CameraSnapshot.tangent)
        for probe in probes.dropFirst(2) {
            XCTAssertEqual(probe.position.z, 1.03, accuracy: 0.000001)
            XCTAssertEqual(abs(probe.position.x - eye.x), height * 2, accuracy: 0.000001)
            XCTAssertEqual(abs(probe.position.y - eye.y), height, accuracy: 0.000001)
        }
        let backward = CameraSnapshot(position: eye, forward: SIMD3(0, 0, -1), aspect: 2, inputAt: nil)
        XCTAssertTrue(FluidImmersion.probes(backward).dropFirst().allSatisfy { $0.position.z < 1 })
        let direction = simd_normalize(SIMD3<Float>(1, -1, 1))
        let pitched = CameraSnapshot(position: eye, forward: direction, aspect: 0.5, inputAt: nil)
        for probe in FluidImmersion.probes(pitched).dropFirst() {
            XCTAssertEqual(simd_dot(probe.position - eye, SIMD3<Double>(direction)), 0.05, accuracy: 0.000001)
        }
    }

    func testOrthographicCornersUseTheVisibleSpanWithoutChangingTheEye() {
        let camera = CameraSnapshot(position: SIMD3(8, 4, 8), forward: SIMD3(0, 0, 1), aspect: 2, inputAt: nil, orthographicSpan: 64)
        let probes = FluidImmersion.probes(camera)
        XCTAssertEqual(probes[0].position, camera.position)
        for probe in probes.dropFirst(2) {
            XCTAssertEqual(abs(probe.position.x - camera.position.x), 64)
            XCTAssertEqual(abs(probe.position.y - camera.position.y), 32)
            XCTAssertEqual(probe.position.z, 8.05, accuracy: 0.000001)
        }
    }

    func testLavaIncludesTheExactSurfaceWhileWaterKeepsTheStrictEyeThreshold() {
        let point = BlockPosition(x: -1, y: 15, z: -1)
        for name in ["water", "lava"] {
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[point.index] = 1
            let column = ChunkColumn(
                address: point.column, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.air, .init(name: "minecraft:" + name, properties: ["level": "0"])], indices: indices)],
                sourceBytes: 0, fingerprint: 0)
            let sample = FluidImmersion.sample(point, column: column, colors: nil)
            XCTAssertEqual(sample.surface, 15 + Double(Float(8) / 9), accuracy: 0.000001)
            XCTAssertTrue(sample.contains(SIMD3(-0.5, sample.surface.nextDown, -0.5)))
            XCTAssertEqual(sample.contains(SIMD3(-0.5, sample.surface, -0.5)), name == "lava")
            XCTAssertFalse(sample.contains(SIMD3(-0.5, sample.surface.nextUp, -0.5)))
            XCTAssertFalse(sample.contains(SIMD3(0.5, sample.surface, -0.5)))
        }
    }
}
