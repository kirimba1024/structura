import Foundation
import WorldModel
import simd

enum EntityObjectMotion {
    static func billboard(_ entity: WorldEntity) -> EntityPartMotion? {
        guard
            [
                "minecraft:experience_orb", "minecraft:dragon_fireball", "minecraft:fishing_bobber", "minecraft:egg", "minecraft:snowball",
                "minecraft:ender_pearl", "minecraft:eye_of_ender", "minecraft:experience_bottle", "minecraft:potion", "minecraft:fireball",
                "minecraft:small_fireball",
            ].contains(entity.id)
        else { return nil }
        return EntityPartMotion(
            joints: [],
            billboard: .init(
                mode: .center, yaw: entity.yaw, pitch: Float(entity.data["Rotation"]?.items.dropFirst().first?.number ?? 0),
                color: entity.id == "minecraft:experience_orb" ? .experienceOrb : nil))
    }

    static func itemRest(_ data: NBT) -> [Float] {
        let phase = Float(EntityIdleMotion.phase(data)).truncatingRemainder(dividingBy: 2 * .pi)
        let age = Float(max(-32768, min(32767, data["Age"]?.integer ?? 0)))
        return [0, 0.1 + 0.1 * Float(sin(Double(phase + age * 0.1))), 0, 0, (phase + age * 0.05).truncatingRemainder(dividingBy: 2 * .pi), 0, 1, 1, 1]
    }

    static func item(_ data: NBT) -> EntityPartMotion {
        let phase = Float(EntityIdleMotion.phase(data)).truncatingRemainder(dividingBy: 2 * .pi)
        let age = Float(max(-32768, min(32767, data["Age"]?.integer ?? 0)))
        let rest = itemRest(data)
        return EntityPartMotion(joints: [
            .init(
                parent: matrix_identity_float4x4, rest: rest,
                channels: [
                    .init(1, offset: 0.1 - rest[1], amplitude: 0.1, frequency: 0.1, phase: phase + age * 0.1, absolute: true),
                    .init(4, offset: -rest[4], amplitude: 1, frequency: 0.05, phase: phase + age * 0.05, waveform: 3, absolute: true),
                ])
        ])
    }
}
