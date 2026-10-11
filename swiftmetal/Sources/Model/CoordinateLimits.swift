import Foundation

enum CoordinateLimits {
    static let horizontal = -30_000_000...30_000_000
    static let height = -2048..<2048

    static func contains(_ point: BlockPosition) -> Bool {
        horizontal.contains(point.x) && horizontal.contains(point.z) && height.contains(point.y)
    }

    static func contains(_ point: SIMD3<Double>) -> Bool {
        (0..<3).allSatisfy { point[$0].isFinite } &&
        point.x >= Double(horizontal.lowerBound) && point.x <= Double(horizontal.upperBound) &&
        point.z >= Double(horizontal.lowerBound) && point.z <= Double(horizontal.upperBound) &&
        point.y >= Double(height.lowerBound) && point.y < Double(height.upperBound)
    }
}

enum DocumentLimits {
    static let cells = 1 << 26
    static let columns = 4096
}
