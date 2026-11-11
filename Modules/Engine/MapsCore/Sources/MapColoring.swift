import Foundation
import Meshing
import WorldModel

package enum MapColoring: String, CaseIterable, Codable, Sendable {
    case material = "Material"
    case height = "Height"
    case slope = "Slope"
    case relief = "Relief"
    package var title: String {
        switch self {
        case .material: "Material"
        case .height: "Height"
        case .slope: "Slope"
        case .relief: "Relief"
        }
    }
}

package struct MapColorStyle: Equatable, Codable, Sendable {
    package var coloring: MapColoring = .material
    package var contours = false

    package func pixels(_ frame: MapFrame, height: WorldHeight, check: @Sendable () throws -> Void = {}) throws -> Data {
        guard coloring != .material || contours, let geometry = frame.geometry,
            geometry.projection.depthAxis == 1, let depths = frame.depths,
            depths.count == frame.width * frame.height
        else { return frame.pixels }
        let scale = frame.pixelScale
        let width = frame.width
        let rows = frame.height
        var values = [Int?](repeating: nil, count: depths.count)
        for index in depths.indices where depths[index] >= 0 && (frame.known?[index] ?? 255) != 0 {
            values[index] = geometry.projection.reverseDepth ? geometry.high.y - Int(depths[index]) : geometry.low.y + Int(depths[index])
        }
        var result = frame.pixels
        try result.withUnsafeMutableBytes { bytes in
            for y in 0..<rows {
                try check()
                for x in 0..<width {
                    let index = x + y * width
                    guard let value = values[index] else { continue }
                    let line =
                        contours
                        && ((x > 0 && values[index - 1].map { floorDiv($0, 8) != floorDiv(value, 8) } == true)
                            || (y > 0 && values[index - width].map { floorDiv($0, 8) != floorDiv(value, 8) } == true))
                    let color: SIMD3<UInt8>?
                    let shade: Double
                    switch coloring {
                    case .height:
                        color = Self.heightColor(value, in: height)
                        shade = 1
                    case .slope:
                        color = Self.gradient(x: x, y: y, width: width, height: rows, step: geometry.step, values: values)
                            .map { Self.slopeColor(atan(hypot($0.x, $0.y)) * 180 / .pi) }
                        shade = 1
                    case .relief:
                        color = nil
                        shade = Self.gradient(x: x, y: y, width: width, height: rows, step: geometry.step, values: values).map { Self.relief($0) } ?? 1
                    case .material:
                        color = nil
                        shade = 1
                    }
                    for py in 0..<scale {
                        for px in 0..<scale {
                            let offset = ((x * scale + px) + (y * scale + py) * frame.imageWidth) * 4
                            guard bytes[offset + 3] != 0 else { continue }
                            for channel in 0..<3 {
                                let value = color?[channel] ?? UInt8(clamping: Int((Double(bytes[offset + channel]) * shade).rounded()))
                                bytes[offset + channel] = line ? UInt8(UInt16(value) * 2 / 5) : value
                            }
                        }
                    }
                }
            }
        }
        try check()
        return result
    }

    package static func gradient(x: Int, y: Int, width: Int, height: Int, step: Int, values: [Int?]) -> SIMD2<Double>? {
        guard x > 0, y > 0, x + 1 < width, y + 1 < height else { return nil }
        var sample: [Double] = []
        for dy in -1...1 {
            for dx in -1...1 {
                guard let value = values[x + dx + (y + dy) * width] else { return nil }
                sample.append(Double(value))
            }
        }
        return SIMD2(
            (sample[2] + 2 * sample[5] + sample[8] - sample[0] - 2 * sample[3] - sample[6]) / Double(8 * step),
            (sample[6] + 2 * sample[7] + sample[8] - sample[0] - 2 * sample[1] - sample[2]) / Double(8 * step))
    }

    package static func relief(_ gradient: SIMD2<Double>) -> Double {
        let lighting = (gradient.x * 0.5 + gradient.y * 0.5 + sqrt(0.5)) / sqrt(1 + gradient.x * gradient.x + gradient.y * gradient.y)
        return 0.45 + 0.55 * max(0, lighting)
    }

    package static func slopeColor(_ degrees: Double) -> SIMD3<UInt8> {
        let t = min(1, max(0, degrees / 60))
        let low = SIMD3<Double>(67, 139, 96)
        let middle = SIMD3<Double>(231, 204, 97)
        let high = SIMD3<Double>(197, 67, 58)
        let color = t < 0.5 ? low * (1 - t * 2) + middle * t * 2 : middle * (2 - t * 2) + high * (t * 2 - 1)
        return SIMD3(UInt8(color.x.rounded()), UInt8(color.y.rounded()), UInt8(color.z.rounded()))
    }

    private static let stops: [SIMD3<Double>] = [SIMD3(40, 79, 128), SIMD3(80, 143, 100), SIMD3(207, 185, 114), SIMD3(247, 242, 222)]

    package static func heightColor(_ value: Int, in height: WorldHeight) -> SIMD3<UInt8> {
        let t = min(1, max(0, Double(value - height.minimum) / Double(max(1, height.height - 1)))) * 3
        let index = min(2, Int(t))
        let fraction = t - Double(index)
        let color = stops[index] * (1 - fraction) + stops[index + 1] * fraction
        return SIMD3(UInt8(color.x.rounded()), UInt8(color.y.rounded()), UInt8(color.z.rounded()))
    }
    package init(coloring: MapColoring = .material, contours: Bool = false) {
        self.coloring = coloring
        self.contours = contours
    }
}
