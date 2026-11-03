import Foundation
import WorldModel

package struct GridOrientation: Hashable, Sendable {
    private let x: SIMD3<Int>
    private let y: SIMD3<Int>
    private let z: SIMD3<Int>
    package static let identity = Self(x: SIMD3(1, 0, 0), y: SIMD3(0, 1, 0), z: SIMD3(0, 0, 1))

    package func vector(_ point: SIMD3<Int>) -> SIMD3<Int> {
        let first = x &* point.x
        let second = y &* point.y
        let third = z &* point.z
        return first &+ second &+ third
    }

    package func rotated(around axis: BlockAxis, quarters: Int) -> Self {
        var result = self
        for _ in 0..<((quarters % 4 + 4) % 4) {
            func turn(_ p: SIMD3<Int>) -> SIMD3<Int> {
                switch axis {
                case .x: SIMD3(p.x, -p.z, p.y)
                case .y: SIMD3(-p.z, p.y, p.x)
                case .z: SIMD3(-p.y, p.x, p.z)
                }
            }
            result = Self(x: turn(result.x), y: turn(result.y), z: turn(result.z))
        }
        return result
    }

    package func mirrored(around axis: BlockAxis) -> Self {
        func reflect(_ p: SIMD3<Int>) -> SIMD3<Int> {
            var p = p
            p[axis.index] = -p[axis.index]
            return p
        }
        return Self(x: reflect(x), y: reflect(y), z: reflect(z))
    }

    package func vector(_ point: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3<Double>(x) * point.x + SIMD3<Double>(y) * point.y + SIMD3<Double>(z) * point.z
    }

    package func composed(with other: Self) -> Self { Self(x: vector(other.x), y: vector(other.y), z: vector(other.z)) }
    package var inverse: Self { Self(x: SIMD3(x.x, y.x, z.x), y: SIMD3(x.y, y.y, z.y), z: SIMD3(x.z, y.z, z.z)) }
    package var reflected: Bool { x.x * (y.y * z.z - y.z * z.y) - y.x * (x.y * z.z - x.z * z.y) + z.x * (x.y * y.z - x.z * y.y) < 0 }

    package func originOffset(size: SIMD3<Int>) -> SIMD3<Int> {
        let pivot = Self.pivotTwice(size)
        let end = vector(size)
        return (pivot &- vector(pivot)) / 2 &+ SIMD3(min(0, end.x), min(0, end.y), min(0, end.z))
    }

    package func pivot(size: SIMD3<Int>) -> SIMD3<Double> {
        let end = vector(size)
        return SIMD3<Double>(vector(Self.pivotTwice(size))) / 2 - SIMD3<Double>(Double(min(0, end.x)), Double(min(0, end.y)), Double(min(0, end.z)))
    }

    private static func pivotTwice(_ size: SIMD3<Int>) -> SIMD3<Int> {
        let odd = (0..<3).filter { size[$0] % 2 != 0 }.count >= 2
        return SIMD3((0..<3).map { (size[$0] % 2 != 0) == odd ? size[$0] : size[$0] - 1 })
    }

    package static func euler(_ quarters: SIMD3<Int>) -> Self {
        identity.rotated(around: .x, quarters: quarters.x).rotated(around: .y, quarters: quarters.y).rotated(around: .z, quarters: quarters.z)
    }
    package var angles: SIMD3<Int> { Self.eulerAngles[self] ?? .zero }

    private static let eulerAngles: [Self: SIMD3<Int>] = {
        var values: [Self: SIMD3<Int>] = [:]
        for x in [0, 1, -1, 2] {
            for y in [0, 1, -1, 2] {
                for z in [0, 1, -1, 2] {
                    let angles = SIMD3(x, y, z)
                    let rotation = euler(angles)
                    let cost = abs(x) + abs(y) + abs(z)
                    if values[rotation].map({ (abs($0.x) + abs($0.y) + abs($0.z)) / 90 > cost }) ?? true { values[rotation] = angles &* 90 }
                }
            }
        }
        return values
    }()

    package var steps: [BlockAxis] { Self.paths[self] ?? [] }

    private static let paths: [Self: [BlockAxis]] = {
        var paths: [Self: [BlockAxis]] = [.identity: []]
        var queue: [Self] = [.identity]
        var index = 0
        while index < queue.count {
            let rotation = queue[index]
            index += 1
            for axis in [BlockAxis.y, .x, .z] {
                let next = rotation.rotated(around: axis, quarters: 1)
                if paths[next] == nil {
                    paths[next] = paths[rotation]! + [axis]
                    queue.append(next)
                }
            }
        }
        return paths
    }()
}
