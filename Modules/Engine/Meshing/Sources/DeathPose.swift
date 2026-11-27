import Foundation
import Minecraft
import WorldModel
import simd

enum DeathPose {
    static func ticks(_ data: NBT) -> Int {
        Int(data["DeathTime"]?.javaShort ?? 0)
    }

    static func active(_ entity: WorldEntity) -> Bool {
        entity.id.hasPrefix("minecraft:") && ticks(entity.data) > 0
            && (LivingRootPose.supported.contains(entity.id.minecraftPath) || entity.id == "minecraft:player")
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
