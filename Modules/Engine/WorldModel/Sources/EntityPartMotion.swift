import Foundation
import simd

package struct EntityPartTransform: Hashable, Sendable {
    package let x: SIMD4<Float>
    package let y: SIMD4<Float>
    package let z: SIMD4<Float>
    package static let identity = Self(matrix_identity_float4x4)

    package init(_ matrix: simd_float4x4) {
        let rows = matrix.transpose
        x = rows.columns.0
        y = rows.columns.1
        z = rows.columns.2
    }

    package var matrix: simd_float4x4 { simd_float4x4(x, y, z, SIMD4(0, 0, 0, 1)).transpose }
    package func point(_ value: SIMD3<Float>) -> SIMD3<Float> {
        let point = SIMD4(value, 1)
        return SIMD3(simd_dot(x, point), simd_dot(y, point), simd_dot(z, point))
    }
    package var valid: Bool { [x, y, z].allSatisfy { row in (0..<4).allSatisfy { row[$0].isFinite && abs(row[$0]) <= 1_048_576 } } }

    package static func local(_ values: [Float]) -> simd_float4x4 {
        local(
            translation: SIMD3(values[0], values[1], values[2]), rotation: SIMD3(values[3], values[4], values[5]), scale: SIMD3(values[6], values[7], values[8])
        )
    }

    package static func local(translation: SIMD3<Float>, rotation: SIMD3<Float>, scale: SIMD3<Float>) -> simd_float4x4 {
        let rx = simd_float4x4(simd_quatf(angle: rotation.x, axis: SIMD3(1, 0, 0)))
        let ry = simd_float4x4(simd_quatf(angle: rotation.y, axis: SIMD3(0, 1, 0)))
        let rz = simd_float4x4(simd_quatf(angle: rotation.z, axis: SIMD3(0, 0, 1)))
        var offset = matrix_identity_float4x4
        offset.columns.3 = SIMD4(translation, 1)
        return offset * rz * ry * rx * simd_float4x4(diagonal: SIMD4(scale, 1))
    }
}

package struct EntityPartMotion: Hashable, Sendable {
    package struct Channel: Hashable, Sendable {
        package let component: Int
        package let offset: Float
        package let amplitude: Float
        package let frequency: Float
        package let phase: Float

        package init(_ component: Int, offset: Float = 0, amplitude: Float, frequency: Float, phase: Float = 0) {
            self.component = component
            self.offset = offset
            self.amplitude = amplitude
            self.frequency = frequency
            self.phase = phase
        }
        var valid: Bool { (0..<9).contains(component) && [offset, amplitude, frequency, phase].allSatisfy { $0.isFinite && abs($0) <= 65_536 } }
    }

    package struct Joint: Hashable, Sendable {
        package let parent: EntityPartTransform
        package let inverseRest: EntityPartTransform
        package let translation: SIMD3<Float>
        package let rotation: SIMD3<Float>
        package let scale: SIMD3<Float>
        package let channels: [Channel]

        package init(parent: simd_float4x4, rest: [Float], channels: [Channel]) {
            self.parent = EntityPartTransform(parent)
            inverseRest = EntityPartTransform((parent * EntityPartTransform.local(rest)).inverse)
            translation = SIMD3(rest[0], rest[1], rest[2])
            rotation = SIMD3(rest[3], rest[4], rest[5])
            scale = SIMD3(rest[6], rest[7], rest[8])
            self.channels = channels
        }
        var valid: Bool {
            parent.valid && inverseRest.valid
                && [translation, rotation, scale].allSatisfy { v in (0..<3).allSatisfy { v[$0].isFinite && abs(v[$0]) <= 65_536 } }
                && !channels.isEmpty && channels.count <= 16 && channels.allSatisfy(\.valid)
        }
        var byteCount: Int { MemoryLayout<Self>.stride + channels.count * MemoryLayout<Channel>.stride }
    }

    package let joints: [Joint]
    package let placement: EntityPartTransform
    package let inversePlacement: EntityPartTransform
    package let phaseTicks: Double

    package init(joints: [Joint], placement: simd_float4x4 = matrix_identity_float4x4, phaseTicks: Double = 0) {
        self.joints = joints
        self.placement = EntityPartTransform(placement)
        inversePlacement = EntityPartTransform(placement.inverse)
        self.phaseTicks = phaseTicks
    }

    package init(pivot: SIMD3<Float>, axis: SIMD3<Float>, amplitude: Float) {
        var parent = simd_float4x4(simd_quatf(from: SIMD3<Float>(1, 0, 0), to: simd_normalize(axis)))
        parent.columns.3 = SIMD4(pivot, 1)
        self.init(joints: [
            Joint(
                parent: parent, rest: [0, 0, 0, 0, 0, 0, 1, 1, 1],
                channels: [Channel(3, amplitude: amplitude, frequency: 0.067)])
        ])
    }

    package func placed(_ matrix: simd_float4x4) -> Self { Self(joints: joints, placement: matrix * placement.matrix, phaseTicks: phaseTicks) }
    package func translated(_ offset: SIMD3<Float>) -> Self {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4(offset, 1)
        return placed(matrix)
    }
    package var valid: Bool {
        !joints.isEmpty && joints.count <= 32 && joints.allSatisfy(\.valid) && placement.valid && inversePlacement.valid
            && phaseTicks.isFinite && abs(phaseTicks) <= 65_536
    }
    package var byteCount: Int { MemoryLayout<Self>.stride + joints.reduce(0) { $0 + $1.byteCount } }
}
