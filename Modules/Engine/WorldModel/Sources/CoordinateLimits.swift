import Foundation

package enum CoordinateLimits {
    package static let horizontal = -30_000_000...30_000_000
    package static let height = -2048..<2048

    package static func contains(_ point: BlockPosition) -> Bool {
        horizontal.contains(point.x) && horizontal.contains(point.z) && height.contains(point.y)
    }

    package static func contains(_ point: SIMD3<Double>) -> Bool {
        (0..<3).allSatisfy { point[$0].isFinite } &&
        point.x >= Double(horizontal.lowerBound) && point.x <= Double(horizontal.upperBound) &&
        point.z >= Double(horizontal.lowerBound) && point.z <= Double(horizontal.upperBound) &&
        point.y >= Double(height.lowerBound) && point.y < Double(height.upperBound)
    }
}

package enum DocumentLimits {
    package static let cells = 1 << 26
    package static let columns = 4096
}
