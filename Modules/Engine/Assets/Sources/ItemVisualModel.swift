import Foundation
import WorldModel
import simd

package struct ItemGUITransform: Decodable, Sendable, Equatable {
    package var rotation = SIMD3<Float>.zero
    package var translation = SIMD3<Float>.zero
    package var scale = SIMD3<Float>(repeating: 1)
    private enum CodingKeys: String, CodingKey { case rotation, translation, scale }

    package init() {}
    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func vector(_ key: CodingKeys, default fallback: Float) throws -> SIMD3<Float> {
            let array = try values.decodeIfPresent([Float].self, forKey: key) ?? Array(repeating: fallback, count: 3)
            guard array.count == 3, array.allSatisfy({ $0.isFinite && abs($0) <= 3600 }) else { throw WorldError.invalid("Invalid item GUI transform") }
            return SIMD3(array[0], array[1], array[2])
        }
        rotation = try vector(.rotation, default: 0)
        translation = min(SIMD3(repeating: 80), max(SIMD3(repeating: -80), try vector(.translation, default: 0)))
        scale = min(SIMD3(repeating: 4), max(SIMD3(repeating: -4), try vector(.scale, default: 1)))
    }

    package func apply(_ position: SIMD3<Float>) -> SIMD3<Float> {
        rotate((position - SIMD3(repeating: 0.5)) * scale) + translation / 16
    }
    package func rotate(_ normal: SIMD3<Float>) -> SIMD3<Float> {
        var value = normal
        for axis in [2, 1, 0] { value = ModelGeometry.rotate(value, axis: axis, degrees: rotation[axis]) }
        return value
    }
}

package struct ItemVisualModel: Sendable {
    package let layers: [String]
    package let elements: [ModelElement]
    package let textures: [String: String]
    package let transform: ItemGUITransform
    package let frontLight: Bool
    package let special: Bool
    package let tints: [UInt32]
    package var transforms: [String: ItemGUITransform] = [:]
}
