import WorldModel
import Foundation
import simd

struct ModelApplication: Decodable, Hashable {
    let model: String
    var x = 0
    var y = 0
    var z = 0
    var uvlock = false
    var weight = 1
    private enum CodingKeys: String, CodingKey { case model,x,y,z,uvlock,weight }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = try c.decode(String.self,forKey: .model)
        x = try c.decodeIfPresent(Int.self,forKey: .x) ?? 0
        y = try c.decodeIfPresent(Int.self,forKey: .y) ?? 0
        z = try c.decodeIfPresent(Int.self,forKey: .z) ?? 0
        uvlock = try c.decodeIfPresent(Bool.self,forKey: .uvlock) ?? false
        weight = try c.decodeIfPresent(Int.self,forKey: .weight) ?? 1
        guard [x,y,z].allSatisfy({ [0,90,180,270].contains($0) }), (1...1024).contains(weight) else {
            throw WorldError.invalid("Invalid blockstate rotation or weight")
        }
    }
}

struct ModelTexture: Decodable {
    let sprite: String
    let forceTranslucent: Bool
    private enum CodingKeys: String, CodingKey { case sprite; case forceTranslucent = "force_translucent" }

    init(from decoder: any Decoder) throws {
        if let value = try? decoder.singleValueContainer().decode(String.self) {
            sprite = value; forceTranslucent = false
        } else {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            sprite = try c.decode(String.self,forKey: .sprite)
            forceTranslucent = try c.decodeIfPresent(Bool.self,forKey: .forceTranslucent) ?? false
        }
    }
}

struct ModelElement: Decodable {
    struct Rotation: Decodable {
        let origin: SIMD3<Float>
        let angles: SIMD3<Float>
        let scale: SIMD3<Float>
        private enum CodingKeys: String, CodingKey { case origin,axis,angle,rescale,x,y,z }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let point = try c.decode([Float].self,forKey: .origin)
            guard point.count == 3,point.allSatisfy(\.isFinite) else { throw WorldError.invalid("Invalid model rotation origin") }
            origin = SIMD3(point[0],point[1],point[2])
            var angles = SIMD3<Float>.zero,scale = SIMD3<Float>(repeating: 1)
            if let name = try c.decodeIfPresent(String.self,forKey: .axis) {
                guard let axis = ["x","y","z"].firstIndex(of: name) else { throw WorldError.invalid("Invalid model rotation axis") }
                let angle = try c.decode(Float.self,forKey: .angle)
                guard angle.isFinite else { throw WorldError.invalid("Invalid model rotation angle") }
                angles[axis] = angle.truncatingRemainder(dividingBy: 360)
                if try c.decodeIfPresent(Bool.self,forKey: .rescale) == true {
                    let cosine = abs(cos(angles[axis] * .pi/180))
                    guard cosine > 0.0001 else { throw WorldError.invalid("Model rotation cannot be rescaled at this angle") }
                    scale = SIMD3(repeating: 1/cosine); scale[axis] = 1
                }
            } else {
                guard !c.contains(.angle) else { throw WorldError.invalid("Model rotation angle requires an axis") }
                angles = SIMD3(try c.decodeIfPresent(Float.self,forKey: .x) ?? 0,
                               try c.decodeIfPresent(Float.self,forKey: .y) ?? 0,
                               try c.decodeIfPresent(Float.self,forKey: .z) ?? 0)
                guard (0..<3).allSatisfy({ angles[$0].isFinite }) else { throw WorldError.invalid("Invalid model rotation angles") }
                angles = SIMD3(angles.x.truncatingRemainder(dividingBy: 360),angles.y.truncatingRemainder(dividingBy: 360),angles.z.truncatingRemainder(dividingBy: 360))
            }
            self.angles = angles; self.scale = scale
        }

        func rotate(_ point: SIMD3<Float>) -> SIMD3<Float> {
            var result = point
            for axis in 0..<3 { result = ModelGeometry.rotate(result,axis: axis,degrees: angles[axis]) }
            return result
        }
    }

    struct Face: Decodable { let uv: [Float]?; let texture: String; let cullface: String?; let rotation: Int?; let tintindex: Int? }
    let from: [Float]
    let to: [Float]
    let rotation: Rotation?
    let shade: Bool?
    let shadeDirectionOverride: String?
    let faces: [String:Face]
    private enum CodingKeys: String, CodingKey {
        case from,to,rotation,shade,faces
        case shadeDirectionOverride = "shade_direction_override"
    }
}

struct ModelDefinition: Decodable {
    let parent: String?
    var textures: [String:ModelTexture]?
    var elements: [ModelElement]?
}
