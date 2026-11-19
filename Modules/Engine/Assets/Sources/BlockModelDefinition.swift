import Foundation
import WorldModel
import simd

package struct ModelApplication: Decodable, Hashable {
    package let model: String
    package var x = 0
    package var y = 0
    package var z = 0
    package var uvlock = false
    package var weight = 1
    private enum CodingKeys: String, CodingKey { case model, x, y, z, uvlock, weight }

    package init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = try c.decode(String.self, forKey: .model)
        x = try c.decodeIfPresent(Int.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Int.self, forKey: .y) ?? 0
        z = try c.decodeIfPresent(Int.self, forKey: .z) ?? 0
        uvlock = try c.decodeIfPresent(Bool.self, forKey: .uvlock) ?? false
        weight = try c.decodeIfPresent(Int.self, forKey: .weight) ?? 1
        guard [x, y, z].allSatisfy({ [0, 90, 180, 270].contains($0) }), (1...1024).contains(weight) else {
            throw WorldError.invalid("Invalid blockstate rotation or weight")
        }
    }
}

package struct ModelTexture: Decodable, Sendable {
    package let sprite: String
    package let forceTranslucent: Bool
    private enum CodingKeys: String, CodingKey {
        case sprite
        case forceTranslucent = "force_translucent"
    }

    package init(from decoder: any Decoder) throws {
        if let value = try? decoder.singleValueContainer().decode(String.self) {
            sprite = value
            forceTranslucent = false
        } else {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            sprite = try c.decode(String.self, forKey: .sprite)
            forceTranslucent = try c.decodeIfPresent(Bool.self, forKey: .forceTranslucent) ?? false
        }
    }
}

package struct ModelElement: Decodable, Sendable {
    package struct Rotation: Decodable, Sendable {
        package let origin: SIMD3<Float>
        package let angles: SIMD3<Float>
        package let scale: SIMD3<Float>
        private enum CodingKeys: String, CodingKey { case origin, axis, angle, rescale, x, y, z }

        package init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let point = try c.decode([Float].self, forKey: .origin)
            guard point.count == 3, point.allSatisfy(\.isFinite) else { throw WorldError.invalid("Invalid model rotation origin") }
            origin = SIMD3(point[0], point[1], point[2])
            var angles = SIMD3<Float>.zero
            var scale = SIMD3<Float>(repeating: 1)
            if let name = try c.decodeIfPresent(String.self, forKey: .axis) {
                guard let axis = ["x", "y", "z"].firstIndex(of: name) else { throw WorldError.invalid("Invalid model rotation axis") }
                let angle = try c.decode(Float.self, forKey: .angle)
                guard angle.isFinite else { throw WorldError.invalid("Invalid model rotation angle") }
                angles[axis] = angle.truncatingRemainder(dividingBy: 360)
                if try c.decodeIfPresent(Bool.self, forKey: .rescale) == true {
                    let cosine = abs(cos(angles[axis] * .pi / 180))
                    guard cosine > 0.0001 else { throw WorldError.invalid("Model rotation cannot be rescaled at this angle") }
                    scale = SIMD3(repeating: 1 / cosine)
                    scale[axis] = 1
                }
            } else {
                guard !c.contains(.angle) else { throw WorldError.invalid("Model rotation angle requires an axis") }
                angles = SIMD3(
                    try c.decodeIfPresent(Float.self, forKey: .x) ?? 0,
                    try c.decodeIfPresent(Float.self, forKey: .y) ?? 0,
                    try c.decodeIfPresent(Float.self, forKey: .z) ?? 0)
                guard (0..<3).allSatisfy({ angles[$0].isFinite }) else { throw WorldError.invalid("Invalid model rotation angles") }
                angles = SIMD3(
                    angles.x.truncatingRemainder(dividingBy: 360), angles.y.truncatingRemainder(dividingBy: 360), angles.z.truncatingRemainder(dividingBy: 360))
            }
            self.angles = angles
            self.scale = scale
        }

        package func rotate(_ point: SIMD3<Float>) -> SIMD3<Float> {
            var result = point
            for axis in 0..<3 { result = ModelGeometry.rotate(result, axis: axis, degrees: angles[axis]) }
            return result
        }
    }

    package struct Face: Decodable, Sendable {
        package let uv: [Float]?
        package let texture: String
        package let cullface: String?
        package let rotation: Int?
        package let tintindex: Int?
        package init(uv: [Float]?, texture: String, cullface: String?, rotation: Int?, tintindex: Int?) {
            self.uv = uv
            self.texture = texture
            self.cullface = cullface
            self.rotation = rotation
            self.tintindex = tintindex
        }
    }
    package let from: [Float]
    package let to: [Float]
    package let rotation: Rotation?
    package let shade: Bool?
    package let shadeDirectionOverride: String?
    package let faces: [String: Face]
    private enum CodingKeys: String, CodingKey {
        case from, to, rotation, shade, faces
        case shadeDirectionOverride = "shade_direction_override"
    }
    package init(from: [Float], to: [Float], rotation: Rotation?, shade: Bool?, shadeDirectionOverride: String?, faces: [String: Face]) {
        self.from = from
        self.to = to
        self.rotation = rotation
        self.shade = shade
        self.shadeDirectionOverride = shadeDirectionOverride
        self.faces = faces
    }
}

package struct ModelDefinition: Decodable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case parent
        case textures
        case elements
        case display
        case guiLight = "gui_light"
        case ambientOcclusion = "ambientocclusion"
    }

    package let parent: String?
    package var textures: [String: ModelTexture]?
    package var elements: [ModelElement]?
    package var display: [String: ItemGUITransform]?
    package var guiLight: String?
    package var ambientOcclusion: Bool?
    package init(parent: String?, textures: [String: ModelTexture]? = nil, elements: [ModelElement]? = nil) {
        self.parent = parent
        self.textures = textures
        self.elements = elements
    }
}
