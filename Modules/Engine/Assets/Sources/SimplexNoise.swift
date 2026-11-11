import Foundation

package struct LegacyRandom {
    private static let mask: UInt64 = (1 << 48) - 1
    private var seed: UInt64

    package init(seed: Int64) { self.seed = (UInt64(bitPattern: seed) ^ 0x5_DEEC_E66D) & Self.mask }

    package mutating func next(bits: Int) -> Int32 {
        seed = (seed &* 0x5_DEEC_E66D &+ 0xB) & Self.mask
        return Int32(truncatingIfNeeded: seed >> UInt64(48 - bits))
    }

    package mutating func nextInt(_ bound: Int32) -> Int32 {
        if bound & (bound - 1) == 0 { return Int32(truncatingIfNeeded: (Int64(bound) * Int64(next(bits: 31))) >> 31) }
        while true {
            let bits = next(bits: 31)
            let value = bits % bound
            if bits &- value &+ (bound &- 1) >= 0 { return value }
        }
    }

    package mutating func nextDouble() -> Double {
        let high = Int64(next(bits: 26))
        let low = Int64(next(bits: 27))
        return Double((high << 27) + low) * 0x1.0p-53
    }
    package mutating func nextFloat() -> Float { Float(next(bits: 24)) * 0x1.0p-24 }
}

package struct SimplexNoise: Sendable {
    package static let biomeInfo = SimplexNoise(seed: 2345)
    private static let gradients: [(Double, Double)] = [
        (1, 1), (-1, 1), (1, -1), (-1, -1), (1, 0), (-1, 0), (1, 0), (-1, 0),
        (0, 1), (0, -1), (0, 1), (0, -1), (1, 1), (0, -1), (-1, 1), (0, -1),
    ]
    private static let skew = 0.5 * (sqrt(3.0) - 1.0)
    private static let unskew = (3.0 - sqrt(3.0)) / 6.0
    private let permutation: [Int]

    package init(seed: Int64) {
        var random = LegacyRandom(seed: seed)
        self.init(random: &random)
    }

    package init(random: inout LegacyRandom) {
        for _ in 0..<3 { _ = random.nextDouble() }
        var values = Array(0..<256)
        for i in 0..<256 { values.swapAt(i, i + Int(random.nextInt(Int32(256 - i)))) }
        permutation = values
    }

    package func value(_ x: Double, _ y: Double) -> Double {
        let s = (x + y) * Self.skew
        let i = Int(floor(x + s))
        let j = Int(floor(y + s))
        let t = Double(i + j) * Self.unskew
        let x0 = x - (Double(i) - t)
        let y0 = y - (Double(j) - t)
        let (i1, j1) = x0 > y0 ? (1, 0) : (0, 1)
        let x1 = x0 - Double(i1) + Self.unskew
        let y1 = y0 - Double(j1) + Self.unskew
        let x2 = x0 - 1.0 + 2.0 * Self.unskew
        let y2 = y0 - 1.0 + 2.0 * Self.unskew
        let ii = i & 255
        let jj = j & 255
        let n0 = corner(p(ii + p(jj)) % 12, x0, y0)
        let n1 = corner(p(ii + i1 + p(jj + j1)) % 12, x1, y1)
        let n2 = corner(p(ii + 1 + p(jj + 1)) % 12, x2, y2)
        return 70.0 * (n0 + n1 + n2)
    }

    private func p(_ index: Int) -> Int { permutation[index & 255] }

    private func corner(_ gradient: Int, _ x: Double, _ y: Double) -> Double {
        var falloff = 0.5 - x * x - y * y
        guard falloff >= 0 else { return 0 }
        falloff *= falloff
        let g = Self.gradients[gradient]
        return falloff * falloff * (g.0 * x + g.1 * y)
    }
}
