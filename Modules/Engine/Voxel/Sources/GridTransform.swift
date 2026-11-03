import Foundation
import WorldModel

package struct GridTransform: Equatable, Sendable {
    package var orientation = GridOrientation.identity
    package var translation = SIMD3<Int>.zero
    package static let identity = Self()

    package func origin(of selection: BlockSelection) -> BlockPosition {
        let end = orientation.vector(selection.dimensions &- SIMD3(repeating: 1))
        let offset = SIMD3(min(0, end.x), min(0, end.y), min(0, end.z))
        return .zero + (orientation.vector(SIMD3(selection.lower.x, selection.lower.y, selection.lower.z)) &+ translation &+ offset)
    }

    package func point(_ point: SIMD3<Double>) -> SIMD3<Double> {
        orientation.vector(point - 0.5) + SIMD3<Double>(translation) + 0.5
    }

    package func moved(by offset: SIMD3<Int>) -> Self {
        var result = self
        result.translation = result.translation &+ offset
        return result
    }

    package func applying(_ next: GridOrientation, around pivot: SIMD3<Double>) throws -> Self {
        let twice = (pivot - 0.5) * 2
        guard (0..<3).allSatisfy({ twice[$0].isFinite && abs(twice[$0]) <= 120_000_002 && twice[$0] == twice[$0].rounded() }) else {
            throw WorldError.invalid("Choose a rotation pivot on the block grid")
        }
        let center = SIMD3<Int>(twice)
        let offset = center &- next.vector(center)
        guard (0..<3).allSatisfy({ offset[$0] % 2 == 0 }) else {
            throw WorldError.invalid("This pivot places blocks between cells; choose a selection axis or edge")
        }
        return Self(orientation: next.composed(with: orientation), translation: next.vector(translation) &+ offset / 2)
    }
}
