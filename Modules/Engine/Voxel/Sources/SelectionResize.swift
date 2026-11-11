import Minecraft
import WorldModel

package struct SelectionResize: Equatable, Sendable {
    package struct Grip: Hashable, Sendable {
        package let sides: SIMD3<Int>
        package init(_ x: Int, _ y: Int, _ z: Int) { sides = SIMD3(x, y, z) }
        package var axes: [Int] { (0..<3).filter { sides[$0] != 0 } }
        package static let all: [Self] = (-1...1).flatMap { x in
            (-1...1).flatMap { y in (-1...1).compactMap { z in x == 0 && y == 0 && z == 0 ? nil : Self(x, y, z) } }
        }
    }
    package let a: BlockPosition
    package let b: BlockPosition
    package let grip: Grip
    package let height: ClosedRange<Int>
    package init(a: BlockPosition, b: BlockPosition, grip: Grip, height: ClosedRange<Int> = WorldLimits.height.lowerBound...(WorldLimits.height.upperBound - 1))
    {
        self.a = a
        self.b = b
        self.grip = grip
        self.height = height
    }

    package func resized(by offset: SIMD3<Int>) -> (a: BlockPosition, b: BlockPosition) {
        var a = SIMD3(self.a.x, self.a.y, self.a.z)
        var b = SIMD3(self.b.x, self.b.y, self.b.z)
        for axis in grip.axes {
            let low = min(a[axis], b[axis])
            let high = max(a[axis], b[axis])
            let limits = axis == 1 ? height : WorldLimits.horizontal
            let value = grip.sides[axis] < 0 ? low : high
            let delta = offset[axis].addingReportingOverflow(value)
            let proposed = delta.overflow ? (offset[axis] < 0 ? limits.lowerBound : limits.upperBound) : delta.partialValue
            let clamped = min(limits.upperBound, max(limits.lowerBound, proposed))
            let next = grip.sides[axis] < 0 ? min(high, clamped) : max(low, clamped)
            let movesA = grip.sides[axis] < 0 ? a[axis] <= b[axis] : a[axis] > b[axis]
            if movesA { a[axis] = next } else { b[axis] = next }
        }
        return (BlockPosition(x: a.x, y: a.y, z: a.z), BlockPosition(x: b.x, y: b.y, z: b.z))
    }
}
