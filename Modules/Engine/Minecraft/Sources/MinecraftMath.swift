import Foundation

package enum MinecraftMath {
    package static func sine(_ angle: Float) -> Float {
        guard angle.isFinite else { return 0 }
        let scaled = angle * 10430.378
        let value = scaled >= Float(Int32.max) ? Int(Int32.max) : scaled <= Float(Int32.min) ? Int(Int32.min) : Int(scaled)
        return Float(sin(Double(value & 65535) * Double.pi * 2 / 65536))
    }
}
