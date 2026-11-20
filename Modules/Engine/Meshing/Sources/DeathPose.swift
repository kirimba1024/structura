import Foundation
import Minecraft
import WorldModel
import simd

enum DeathPose {
    static func ticks(_ data: NBT) -> Int {
        switch data["DeathTime"] {
        case .byte(let value)?: Int(value)
        case .short(let value)?: Int(value)
        case .int(let value)?: Int(Int16(truncatingIfNeeded: value))
        case .long(let value)?: Int(Int16(truncatingIfNeeded: value))
        case .float(let value)?: short(Double(value))
        case .double(let value)?: short(value)
        default: 0
        }
    }

    private static func short(_ value: Double) -> Int {
        let integer: Int32
        if value.isNaN {
            integer = 0
        } else if value < Double(Int32.min) || value >= Double(Int32.max) {
            integer = .max
        } else {
            integer = Int32(value.rounded(.down))
        }
        return Int(Int16(truncatingIfNeeded: integer))
    }

    static func active(_ entity: WorldEntity) -> Bool {
        entity.id.hasPrefix("minecraft:") && ticks(entity.data) > 0
            && (LivingRootPose.common.contains(entity.id.minecraftPath)
                || ["camel", "player", "pufferfish", "slime", "magma_cube", "phantom", "wither"].contains(entity.id.minecraftPath))
    }

    static func angle(_ kind: String) -> Float {
        if ["armor_stand", "ender_dragon", "squid", "glow_squid"].contains(kind) { return 0 }
        return ["spider", "cave_spider", "silverfish", "endermite"].contains(kind) ? .pi : .pi / 2
    }

    static func factor(_ ticks: Float) -> Float {
        ticks > 1 ? min(1, sqrt((ticks - 1) / 20 * 1.6)) : 0
    }

    static func rotation(_ entity: WorldEntity) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: factor(Float(ticks(entity.data))) * angle(entity.id.minecraftPath), axis: SIMD3(0, 0, 1)))
    }

    static func transform(_ entity: WorldEntity, baseline: Float) -> simd_float4x4? {
        guard active(entity) else { return nil }
        var pivot = matrix_identity_float4x4
        pivot.columns.3.y = baseline
        return pivot * rotation(entity) * pivot.inverse
    }
}
