package enum WorldLimits {
    package static let horizontal = -30_000_000...30_000_000
    package static let serializedMagnitudeExclusive = Double(horizontal.upperBound) + 1
    package static let height = -2048..<2048

    package static func contains(x: Int, y: Int, z: Int) -> Bool {
        horizontal.contains(x) && horizontal.contains(z) && height.contains(y)
    }

    package static func contains(x: Double, y: Double, z: Double) -> Bool {
        x.isFinite && y.isFinite && z.isFinite &&
        x >= Double(horizontal.lowerBound) && x <= Double(horizontal.upperBound) &&
        z >= Double(horizontal.lowerBound) && z <= Double(horizontal.upperBound) &&
        y >= Double(height.lowerBound) && y < Double(height.upperBound)
    }
}
