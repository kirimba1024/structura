package enum ChunkLayout {
    package static let coordinateBits = 4
    package static let side = 1 << coordinateBits
    package static let localMask = side - 1
    package static let layer = side * side
    package static let cells = layer * side
    package static let biomeScale = 4
    package static let biomeSide = side / biomeScale
    package static let biomeLayer = biomeSide * biomeSide
    package static let biomeCells = biomeLayer * biomeSide
}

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
