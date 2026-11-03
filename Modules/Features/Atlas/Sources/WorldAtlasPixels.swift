import Foundation
import WorldModel

extension WorldAtlasImage {
    package func pixels(paper: SIMD4<Float>, check: @Sendable () throws -> Void = {}) throws -> Data {
        let count = key.side * key.side
        guard rgba.count == count * 4, known.count == count, (0..<4).allSatisfy({ paper[$0].isFinite }) else {
            throw WorldError.invalid("Invalid atlas image pixels")
        }
        func srgb(_ value: Float) -> Float {
            let value = min(1, max(0, value))
            return (value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055) * 255
        }
        let background = SIMD3(srgb(paper.x), srgb(paper.y), srgb(paper.z))
        let opacity = min(1, max(0, paper.w)) / 255
        var result = Data(count: count * 4)
        try result.withUnsafeMutableBytes { output in
            try rgba.withUnsafeBytes { colors in
                try known.withUnsafeBytes { coverage in
                    let output = output.bindMemory(to: UInt8.self)
                    let colors = colors.bindMemory(to: UInt8.self)
                    let coverage = coverage.bindMemory(to: UInt8.self)
                    for index in 0..<count {
                        if index & 4095 == 0 { try check() }
                        let offset = index * 4
                        let alpha = Float(coverage[index]) * opacity
                        let material = Float(colors[offset + 3]) / 255
                        for channel in 0..<3 {
                            output[offset + channel] = UInt8(
                                clamping: Int(((Float(colors[offset + channel]) * material + background[channel] * (1 - material)) * alpha).rounded()))
                        }
                        output[offset + 3] = UInt8(clamping: Int((alpha * 255).rounded()))
                    }
                }
            }
        }
        return result
    }
}
