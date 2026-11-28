import Foundation

package enum MinecraftMath {
    package static func sine(_ angle: Float) -> Float {
        sample(angle, offset: 0)
    }

    package static func cosine(_ angle: Float) -> Float {
        sample(angle, offset: 16384)
    }

    private static func sample(_ angle: Float, offset: Float) -> Float {
        guard angle.isFinite else { return 0 }
        let tableIndexScale: Float = 10430.378
        let tableSize = 65_536
        let scaledIndex = angle * tableIndexScale + offset
        let clampedIndex: Int
        if scaledIndex >= Float(Int32.max) {
            clampedIndex = Int(Int32.max)
        } else if scaledIndex <= Float(Int32.min) {
            clampedIndex = Int(Int32.min)
        } else {
            clampedIndex = Int(scaledIndex)
        }
        let wrappedIndex = clampedIndex & (tableSize - 1)
        return Float(sin(Double(wrappedIndex) * Double.pi * 2 / Double(tableSize)))
    }
}
