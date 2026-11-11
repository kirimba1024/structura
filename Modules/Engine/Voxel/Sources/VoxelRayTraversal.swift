import Foundation
import Minecraft
import WorldModel
import simd

package struct VoxelRayTraversal: IteratorProtocol {
    package struct Cell {
        package let position: BlockPosition
        package let normal: SIMD3<Int>
        package let distance: Double
    }

    private let origin: SIMD3<Double>
    private let inverse: SIMD3<Double>
    private let maximumDistance: Double
    private let step: SIMD3<Int>
    private var position: SIMD3<Int>
    private var crossings: SIMD3<Double>
    private var current: Cell?

    package init?(origin: SIMD3<Double>, direction: SIMD3<Double>, maximumDistance: Double) {
        guard (0..<3).allSatisfy({ origin[$0].isFinite && abs(origin[$0]) < WorldLimits.serializedMagnitudeExclusive && direction[$0].isFinite }),
            simd_length_squared(direction).isFinite, simd_length_squared(direction) > 0, maximumDistance.isFinite, maximumDistance > 0
        else { return nil }
        let normalized = simd_normalize(direction)
        self.origin = origin
        inverse = 1 / normalized
        self.maximumDistance = maximumDistance
        step = SIMD3(direction.x < 0 ? -1 : 1, direction.y < 0 ? -1 : 1, direction.z < 0 ? -1 : 1)
        position = SIMD3(Int(floor(origin.x)), Int(floor(origin.y)), Int(floor(origin.z)))
        var normal = SIMD3<Int>.zero
        for axis in 0..<3 where origin[axis] == floor(origin[axis]) && direction[axis] != 0 {
            if direction[axis] < 0 { position[axis] -= 1 }
            if normal == .zero { normal[axis] = -step[axis] }
        }
        crossings = SIMD3(repeating: .infinity)
        for axis in 0..<3 where direction[axis] != 0 {
            crossings[axis] = (Double(position[axis] + (step[axis] > 0 ? 1 : 0)) - origin[axis]) * inverse[axis]
        }
        current = Cell(position: BlockPosition(x: position.x, y: position.y, z: position.z), normal: normal, distance: 0)
    }

    package mutating func next() -> Cell? {
        guard let result = current else { return nil }
        let distance = min(crossings.x, crossings.y, crossings.z)
        guard distance <= maximumDistance else {
            current = nil
            return result
        }
        var normal = SIMD3<Int>.zero
        for axis in 0..<3 where crossings[axis] == distance {
            position[axis] += step[axis]
            crossings[axis] = (Double(position[axis] + (step[axis] > 0 ? 1 : 0)) - origin[axis]) * inverse[axis]
            if normal == .zero { normal[axis] = -step[axis] }
        }
        current = Cell(position: BlockPosition(x: position.x, y: position.y, z: position.z), normal: normal, distance: distance)
        return result
    }
}
