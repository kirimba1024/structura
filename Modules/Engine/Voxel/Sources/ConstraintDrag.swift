import Foundation
import simd

package struct ConstraintDrag: Sendable {
    package let grabbed: SIMD3<Double>
    private let normal: SIMD3<Double>
    private let axes: [Int]

    package init?(anchor: SIMD3<Double>, axes: [Int], facing: SIMD3<Double>, rayOrigin: SIMD3<Double>, rayDirection: SIMD3<Double>) {
        guard !axes.isEmpty, axes.count <= 2, Set(axes).count == axes.count, axes.allSatisfy({ (0..<3).contains($0) }) else { return nil }
        var normal: SIMD3<Double>
        if axes.count == 1 {
            guard Self.visible(axis: axes[0], facing: facing, previous: true) else { return nil }
            normal = facing
            normal[axes[0]] = 0
        } else {
            normal = .zero
            normal[(0..<3).first { !axes.contains($0) }!] = 1
        }
        let length = simd_length(normal)
        guard length.isFinite, length > 0.01 else { return nil }
        normal /= length
        guard abs(simd_dot(rayDirection, normal)) >= 0.1 else { return nil }
        guard let point = Self.intersection(origin: rayOrigin, direction: rayDirection, point: anchor, normal: normal) else { return nil }
        grabbed = point
        self.normal = normal
        self.axes = axes
    }

    package static func visible(axis: Int, facing: SIMD3<Double>, previous: Bool = false) -> Bool {
        let length = simd_length(facing)
        guard length.isFinite, length > 0.0001 else { return false }
        return abs(facing[axis]) / length < (previous ? 0.99 : 0.97)
    }

    package func offset(origin: SIMD3<Double>, direction: SIMD3<Double>) -> SIMD3<Double>? {
        guard let point = Self.intersection(origin: origin, direction: direction, point: grabbed, normal: normal) else { return nil }
        var result = SIMD3<Double>.zero
        for axis in axes { result[axis] = point[axis] - grabbed[axis] }
        return result
    }

    package static func intersection(origin: SIMD3<Double>, direction: SIMD3<Double>, point: SIMD3<Double>, normal: SIMD3<Double>) -> SIMD3<Double>? {
        let denominator = simd_dot(direction, normal)
        guard denominator.isFinite, abs(denominator) > 1e-6 else { return nil }
        let distance = simd_dot(point - origin, normal) / denominator
        guard distance.isFinite, distance >= 0 else { return nil }
        let result = origin + direction * distance
        guard result.x.isFinite, result.y.isFinite, result.z.isFinite else { return nil }
        return result
    }
}
