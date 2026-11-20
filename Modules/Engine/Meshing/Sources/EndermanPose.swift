import Formats
import WorldModel
import simd

package enum EndermanPose {
    package static func block(_ saved: NBT) throws -> BlockState? {
        block(saved, catalog: try BlockCatalog.shared.get())
    }

    package static func block(_ saved: NBT, catalog: BlockCatalog) -> BlockState? {
        guard let name = saved["Name"]?.text, let definition = catalog.blocks[name] else { return nil }
        var properties = definition.defaults
        if let savedProperties = saved["Properties"] {
            guard case .compound(let values) = savedProperties else { return nil }
            for (key, value) in values {
                guard let text = value.text, definition.properties[key]?.contains(text) == true else { return nil }
                properties[key] = text
            }
        }
        return BlockState(name: name, properties: properties)
    }

    package static func carrying(_ data: NBT) -> Bool {
        guard data["id"]?.text == "minecraft:enderman", case .success(let catalog) = BlockCatalog.shared else { return false }
        return data["carriedBlockState"].flatMap { block($0, catalog: catalog) }.map { !$0.isAir } == true
    }

    package static func transform(_ original: [Float], name: String, data: NBT, riding: Bool = false) -> [Float] {
        guard data["id"]?.text == "minecraft:enderman" else { return original }
        var t = original
        switch name {
        case "left_arm", "right_arm":
            if riding { t[3] *= 0.5 }
            guard carrying(data) else { return t }
            t[3] = -0.5
            t[4] = 0
            t[5] = name == "left_arm" ? -0.05 : 0.05
        case "left_leg", "right_leg":
            t[3] = riding ? -0.4 : 0
            if !riding {
                t[4] = name == "left_leg" ? -0.005 : 0.005
                t[5] = t[4]
            }
        default: break
        }
        return t
    }

    package static let blockTransform: simd_float4x4 = {
        func translation(_ value: SIMD3<Float>) -> simd_float4x4 {
            var matrix = matrix_identity_float4x4
            matrix.columns.3 = SIMD4(value, 1)
            return matrix
        }
        func rotation(_ degrees: Float, _ axis: SIMD3<Float>) -> simd_float4x4 {
            simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: axis))
        }
        var scale = matrix_identity_float4x4
        scale.columns.0.x = -0.5
        scale.columns.1.y = -0.5
        scale.columns.2.z = 0.5
        return translation(SIMD3(0, 0.6875, -0.75)) * rotation(20, SIMD3(1, 0, 0)) * rotation(45, SIMD3(0, 1, 0)) * translation(SIMD3(0.25, 0.1875, 0.25))
            * scale * rotation(90, SIMD3(0, 1, 0))
    }()
}
