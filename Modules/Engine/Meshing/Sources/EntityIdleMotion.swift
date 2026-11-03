import Foundation
import WorldModel
import simd

enum EntityIdleMotion {
    static func append(parent: simd_float4x4, rest: [Float], name: String, data: NBT, inherited: EntityPartMotion?) -> EntityPartMotion? {
        let channels = channels(name: name, data: data, rest: rest)
        guard !channels.isEmpty else { return inherited }
        let joint = EntityPartMotion.Joint(parent: parent, rest: rest, channels: channels)
        return EntityPartMotion(joints: (inherited?.joints ?? []) + [joint], phaseTicks: inherited?.phaseTicks ?? phase(data))
    }

    static func phase(_ data: NBT) -> Double {
        guard let identity = EntityIdentity(data) else { return 0 }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for word in identity.words { hash = (hash ^ UInt64(UInt32(bitPattern: word))) &* 1_099_511_628_211 }
        return Double(hash % 1_000_003) / 1000
    }

    private static func channels(name: String, data: NBT, rest: [Float]) -> [EntityPartMotion.Channel] {
        guard let id = data["id"]?.text, id.hasPrefix("minecraft:"), !LivingRootPose.dying(data), LivingRootPose.sleepingPosition(data) == nil else {
            return []
        }
        let kind = String(id.dropFirst(10))
        func wave(_ component: Int, constant: Float = 0, amplitude: Float, frequency: Float, phase: Float = 0) -> EntityPartMotion.Channel {
            .init(component, offset: constant - rest[component], amplitude: amplitude, frequency: frequency, phase: phase)
        }
        switch kind {
        case "blaze":
            guard name.hasPrefix("part"), let index = Int(name.dropFirst(4)), (0..<12).contains(index) else { return [] }
            let ring = index / 4
            let radii: [Float] = [9, 7, 5]
            let speeds: [Float] = [-0.1, 0.03, -0.05]
            let starts: [Float] = [0, .pi / 4, .pi * 0.15]
            let angle = starts[ring] + Float(index % 4) * .pi / 2
            return [
                wave(0, amplitude: radii[ring], frequency: .pi * speeds[ring], phase: angle + .pi / 2),
                wave(2, amplitude: radii[ring], frequency: .pi * speeds[ring], phase: angle),
                wave(
                    1, constant: [-2, 2, 11][ring], amplitude: 1, frequency: ring == 2 ? 0.5 : 0.25,
                    phase: (ring == 2 ? Float(index) * 0.75 : Float(index) * 0.5) + .pi / 2),
            ]
        case "ghast":
            guard name.hasPrefix("tentacle"), let index = Int(name.dropFirst(8)), (0..<9).contains(index) else { return [] }
            return [wave(3, constant: 0.4, amplitude: 0.2, frequency: 0.3, phase: Float(index))]
        case "cod", "tropical_fish":
            guard name == (kind == "cod" ? "tail_fin" : "tail") else { return [] }
            return [wave(4, amplitude: -0.45, frequency: 0.6)]
        case "salmon":
            return name == "body_back" ? [wave(4, amplitude: -0.25, frequency: 0.6)] : []
        case "tadpole":
            return name == "tail" ? [wave(4, amplitude: -0.25, frequency: 0.3)] : []
        case "pufferfish":
            let left = name == "left_fin" || name == "left_blue_fin"
            let right = name == "right_fin" || name == "right_blue_fin"
            guard left || right else { return [] }
            return [wave(5, constant: left ? 0.2 : -0.2, amplitude: left ? -0.4 : 0.4, frequency: 0.2)]
        case "enderman":
            guard ["left_arm", "right_arm"].contains(name), !EndermanPose.carrying(data) else { return [] }
            return [wave(3, amplitude: name.hasPrefix("left") ? -0.025 : 0.025, frequency: 0.067)]
        case "zombie", "husk", "drowned", "zombie_villager", "giant", "skeleton", "stray", "bogged", "wither_skeleton", "piglin", "piglin_brute",
            "zombified_piglin", "player":
            guard ["left_arm", "right_arm", "left_sleeve", "right_sleeve"].contains(name), !EndermanPose.carrying(data) else { return [] }
            let sign: Float = name.hasPrefix("left") ? -1 : 1
            return [
                .init(3, amplitude: sign * 0.05, frequency: 0.067), wave(5, constant: sign * 0.05, amplitude: sign * 0.05, frequency: 0.09, phase: .pi / 2),
            ]
        default: return []
        }
    }
}
