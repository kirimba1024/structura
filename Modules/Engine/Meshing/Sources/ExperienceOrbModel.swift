import Assets
import Minecraft
import WorldModel

enum ExperienceOrbModel {
    static let period = 4 * Double.pi / 20
    static let restTint = tint(at: 0)

    static func icon(_ data: NBT) -> Int {
        let value = Int(data["Value"]?.javaShort ?? 0)
        return [3, 7, 17, 37, 73, 149, 307, 617, 1237, 2477].filter { value >= $0 }.count
    }

    static func tint(at ticks: Float) -> UInt32 {
        let phase = ticks / 2
        let red = UInt32((MinecraftMath.sine(phase) + 1) * 0.5 * 255)
        let blue = UInt32((MinecraftMath.sine(phase + 4.1887903) + 1) * 0.1 * 255)
        return 0x8000_ff00 | red | blue << 16
    }

    static func quad(_ data: NBT, atlas: ObjectAtlas) -> ObjectQuad? {
        let texture = "entity/experience_orb"
        guard atlas.tiles[texture] != nil else { return nil }
        let index = icon(data)
        let lower = SIMD2(Float(index % 4), Float(index / 4)) / 4
        let upper = lower + SIMD2<Float>(repeating: 0.25)
        let uv = [SIMD2(lower.x, upper.y), upper, SIMD2(upper.x, lower.y), lower].map { atlas.uv($0, texture: texture, normalized: true) }
        return ObjectQuad(
            points: [SIMD3(-0.15, 0.025, 0), SIMD3(0.15, 0.025, 0), SIMD3(0.15, 0.325, 0), SIMD3(-0.15, 0.325, 0)], uv: uv, tint: restTint,
            surface: .init(alpha: .blend, cutoff: 0.1, shaded: false, hurtOverlay: false))
    }
}
