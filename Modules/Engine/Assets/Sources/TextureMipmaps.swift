import Foundation

package enum TextureMipmaps {
    package static func hasCutoutAlpha(_ pixels: [UInt8]) -> Bool {
        let alpha = stride(from: 3, to: pixels.count, by: 4)
        return alpha.allSatisfy { pixels[$0] == 0 || pixels[$0] == 255 }
            && alpha.contains { pixels[$0] == 0 } && alpha.contains { pixels[$0] == 255 }
    }

    package static func build(_ pixels: [UInt8], preserveCoverage: Bool) -> [[UInt8]] {
        precondition(pixels.count == TexturePixels.byteCount)
        let cutout = preserveCoverage && hasCutoutAlpha(pixels)
        let coverage = Double(stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] >= 128 }.count) / Double(TexturePixels.pixelCount)
        var result = [pixels]
        var width = TexturePixels.side
        func linear(_ c: UInt8) -> Double {
            let x = Double(c) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        func encode(_ x: Double) -> UInt8 {
            UInt8(min(255, max(0, ((x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055) * 255).rounded())))
        }
        while width > 1 {
            let next = width / 2
            let source = result.last!
            var output = [UInt8](repeating: 0, count: next * next * 4)
            for y in 0..<next {
                for x in 0..<next {
                    var rgb = SIMD3<Double>.zero
                    var alpha = 0.0
                    for dy in 0..<2 {
                        for dx in 0..<2 {
                            let i = ((y * 2 + dy) * width + x * 2 + dx) * 4
                            let a = Double(source[i + 3]) / 255
                            rgb += SIMD3(linear(source[i]), linear(source[i + 1]), linear(source[i + 2])) * a
                            alpha += a
                        }
                    }
                    let i = (y * next + x) * 4
                    if alpha > 0 { rgb /= alpha }
                    output[i] = encode(rgb.x)
                    output[i + 1] = encode(rgb.y)
                    output[i + 2] = encode(rgb.z)
                    output[i + 3] = UInt8((alpha * 255 / 4).rounded())
                }
            }
            if cutout && coverage > 0 && coverage < 1 {
                let alphas = stride(from: 3, to: output.count, by: 4).map { output[$0] }.sorted(by: >)
                let target = max(1, Int((coverage * Double(next * next)).rounded()))
                let threshold = max(1, Int(alphas[min(target - 1, alphas.count - 1)]))
                for i in stride(from: 3, to: output.count, by: 4) { output[i] = UInt8(min(255, Int(output[i]) * 128 / threshold)) }
            }
            result.append(output)
            width = next
        }
        return result
    }
}
