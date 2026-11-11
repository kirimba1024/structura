import Assets
import Formats
import Foundation
import WorldModel
import simd

package struct EntityDisplay {
    package let billboard: EntityPartMotion.Billboard
    let matrix: simd_float4x4

    package static func supports(_ entity: WorldEntity) -> Bool {
        ["minecraft:block_display", "minecraft:item_display", "minecraft:text_display"].contains(entity.id)
    }

    package static func light(_ entity: WorldEntity) throws -> UInt8? {
        guard let brightness = entity.data["brightness"] else { return nil }
        guard let sky = brightness["sky"]?.integer, let block = brightness["block"]?.integer, (0...15).contains(sky), (0...15).contains(block) else {
            throw WorldError.invalid("Display brightness must contain sky and block levels from 0 to 15")
        }
        return UInt8(sky << 4 | block)
    }

    package static func bounds(_ quad: ObjectQuad, motions: [EntityPartMotion]) -> (lower: SIMD3<Float>, upper: SIMD3<Float>) {
        let points = quad.points.map { SIMD3($0.x, $0.y, $0.z) }
        if quad.motionIndex > 0, Int(quad.motionIndex) <= motions.count {
            let motion = motions[Int(quad.motionIndex) - 1]
            if motion.billboard != nil {
                let pivot = motion.placement.point(.zero)
                let radius = points.reduce(Float(0)) { max($0, simd_distance($1, pivot)) }
                return (pivot - SIMD3(repeating: radius), pivot + SIMD3(repeating: radius))
            }
        }
        return (points.reduce(SIMD3(repeating: .infinity), min), points.reduce(SIMD3(repeating: -.infinity), max))
    }

    package init(_ entity: WorldEntity) throws {
        let mode = entity.data["billboard"]?.text ?? "fixed"
        guard let mode = EntityPartMotion.Billboard.Mode(rawValue: mode) else { throw WorldError.invalid("Unknown display billboard mode: " + mode) }
        let rotation = entity.data["Rotation"]?.items ?? []
        billboard = .init(mode: mode, yaw: Float(rotation.first?.number ?? 0), pitch: Float(rotation.dropFirst().first?.number ?? 0))
        guard billboard.valid else { throw WorldError.invalid("Invalid display rotation") }
        let transform = try Self.transform(entity.data["transformation"])
        matrix = simd_float4x4(EntityMotion.orientation(billboard)) * transform
    }

    package func quads(_ entity: WorldEntity, items: EntityItems) throws -> [ObjectQuad]? {
        let quads: [ObjectQuad]?
        switch entity.id {
        case "minecraft:block_display":
            guard let state = entity.data["block_state"], let name = state["Name"]?.text else { return [] }
            var properties: [String: String] = [:]
            if case .compound(let fields)? = state["Properties"] {
                for (key, value) in fields { if let text = value.text { properties[key] = text } }
            }
            quads = items.block(BlockState(name: name, properties: properties), blockEntity: false)?.map { $0.translated(SIMD3(0.5, 0, 0.5)) }
        case "minecraft:item_display":
            guard let item = entity.data["item"] else { return [] }
            let context = entity.data["item_display"]?.text ?? "none"
            guard
                ["none", "thirdperson_lefthand", "thirdperson_righthand", "firstperson_lefthand", "firstperson_righthand", "head", "gui", "ground", "fixed"]
                    .contains(context)
            else { throw WorldError.invalid("Unknown item display context: " + context) }
            var transform = items.library.itemVisuals[item["id"]?.text ?? ""]?.first?.transforms[context] ?? ItemGUITransform()
            if context.hasSuffix("_lefthand") {
                transform =
                    items.library.itemVisuals[item["id"]?.text ?? ""]?.first?.transforms[context]
                    ?? items.library.itemVisuals[item["id"]?.text ?? ""]?.first?.transforms[context.replacingOccurrences(of: "_lefthand", with: "_righthand")]
                    ?? ItemGUITransform()
                transform.rotation.y *= -1
                transform.rotation.z *= -1
                transform.translation.x *= -1
            }
            quads = items.stack(item)?.map { quad in
                quad.reshaped(
                    quad.points.map { point in
                        let p = transform.rotate((SIMD3(point.x, point.y, point.z) - SIMD3(0, 0.5, 0)) * transform.scale) + transform.translation / 16
                        return SIMD3(-p.x, p.y, -p.z)
                    })
            }
        case "minecraft:text_display": quads = try Self.text(entity.data, library: items.library)
        default: return nil
        }
        return try quads?.map { quad in
            let points = quad.points.map { point -> SIMD3<Float> in
                let transformed = matrix * SIMD4(point.x, point.y, point.z, 1)
                return SIMD3(transformed.x, transformed.y, transformed.z)
            }
            guard points.allSatisfy({ p in (0..<3).allSatisfy { p[$0].isFinite && abs(p[$0]) <= 65_536 } }) else {
                throw WorldError.invalid("Display geometry exceeds the supported coordinate limit")
            }
            return quad.reshaped(points)
        }
    }

    private static func vector(_ value: NBT?, count: Int, fallback: [Float]) throws -> [Float] {
        guard let value else { return fallback }
        let numbers = value.items.compactMap(\.number).map(Float.init)
        guard numbers.count == count, value.items.count == count, numbers.allSatisfy({ $0.isFinite && abs($0) <= 1_048_576 }) else {
            throw WorldError.invalid("Invalid display transformation vector")
        }
        return numbers
    }

    private static func rotation(_ value: NBT?) throws -> simd_float4x4 {
        guard let value else { return matrix_identity_float4x4 }
        if case .compound = value {
            let axis = try vector(value["axis"], count: 3, fallback: [0, 1, 0])
            guard let angle = value["angle"]?.number, angle.isFinite, abs(angle) <= 1_048_576, simd_length_squared(SIMD3(axis)) > 0 else {
                throw WorldError.invalid("Invalid display axis-angle rotation")
            }
            return simd_float4x4(simd_quatf(angle: Float(angle), axis: simd_normalize(SIMD3(axis))))
        }
        let parts = try vector(value, count: 4, fallback: [0, 0, 0, 1])
        guard simd_length_squared(SIMD4(parts)) > 0 else { throw WorldError.invalid("Invalid display quaternion") }
        return simd_float4x4(simd_quatf(vector: SIMD4(parts)))
    }

    private static func transform(_ value: NBT?) throws -> simd_float4x4 {
        guard let value else { return matrix_identity_float4x4 }
        if case .compound = value {
            let translation = try vector(value["translation"], count: 3, fallback: [0, 0, 0])
            let scale = try vector(value["scale"], count: 3, fallback: [1, 1, 1])
            var matrix = matrix_identity_float4x4
            matrix.columns.3 = SIMD4(translation[0], translation[1], translation[2], 1)
            return try matrix * rotation(value["left_rotation"]) * simd_float4x4(diagonal: SIMD4(scale[0], scale[1], scale[2], 1))
                * rotation(value["right_rotation"])
        }
        let values = try vector(value, count: 16, fallback: [])
        guard values[12] == 0, values[13] == 0, values[14] == 0, values[15] == 1 else { throw WorldError.invalid("Display transformation must be affine") }
        return simd_float4x4(SIMD4(Array(values[0..<4])), SIMD4(Array(values[4..<8])), SIMD4(Array(values[8..<12])), SIMD4(Array(values[12..<16]))).transpose
    }
}
