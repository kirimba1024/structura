import Foundation
import WorldModel

enum EntityWalkMotion {
    static let quadrupeds: Set<String> = [
        "cow", "mooshroom", "sheep", "pig", "creeper", "goat", "llama", "trader_llama", "panda", "polar_bear", "wolf", "fox",
    ]
    static let humanoids: Set<String> = [
        "enderman", "zombie", "husk", "drowned", "zombie_villager", "giant", "skeleton", "stray", "bogged", "wither_skeleton",
        "piglin", "piglin_brute", "zombified_piglin", "player", "villager", "wandering_trader", "witch", "evoker", "vindicator", "pillager", "illusioner",
    ]
    static func supports(_ kind: String) -> Bool {
        quadrupeds.contains(kind) || humanoids.contains(kind)
            || EntityModelParts.horses.contains(kind)
            || ["chicken", "spider", "cave_spider", "iron_golem", "cat", "ocelot", "rabbit", "ravager", "hoglin", "zoglin", "warden", "strider"].contains(kind)
    }

    static func channels(name: String, data: NBT, rest: [Float], riding: Bool = false) -> [EntityPartMotion.Channel] {
        guard let id = data["id"]?.text, id.hasPrefix("minecraft:") else { return [] }
        let kind = String(id.dropFirst(10))
        func cosine(_ component: Int, amplitude: Float, frequency: Float = 0.6662, phase: Float = 0) -> EntityPartMotion.Channel {
            .init(component, offset: -rest[component], amplitude: amplitude, frequency: frequency, phase: phase + .pi / 2, absolute: true)
        }
        func fixed(_ component: Int, _ value: Float) -> EntityPartMotion.Channel {
            .init(component, offset: value - rest[component], amplitude: 0, frequency: 0, absolute: true)
        }
        if ["piglin", "piglin_brute", "zombified_piglin"].contains(kind), name == "left_ear" || name == "right_ear" {
            let left = name == "left_ear"
            return [
                .init(
                    5, offset: (left ? -.pi / 6 : .pi / 6) - rest[5], amplitude: left ? -0.48 : 0.48, frequency: left ? 0.72 : 0.6,
                    phase: .pi / 2, absolute: true)
            ]
        }
        if kind == "cat" || kind == "ocelot", name == "tail2" {
            return [.init(3, offset: 1.7278761 - rest[3], amplitude: .pi / 4, frequency: 1, phase: .pi / 2, absolute: true)]
        }
        if kind == "wolf", name == "tail" {
            return [cosine(4, amplitude: (data["AngerTime"]?.number ?? 0) > 0 ? 0 : 1.4)]
        }
        if kind == "hoglin" || kind == "zoglin", name == "left_ear" || name == "right_ear" {
            return [.init(5, amplitude: name == "left_ear" ? 1 : -1, frequency: 1)]
        }
        if EntityModelParts.horses.contains(kind) {
            if name == "head_parts" { return [.init(3, amplitude: 0.15, frequency: 0.8, phase: .pi / 2)] }
            if name == "tail" { return [fixed(1, -4), fixed(2, 4), fixed(3, .pi / 6 + 0.75)] }
            if name.hasSuffix("_leg") {
                let front = name.contains("_front_")
                let alternate = name.hasPrefix("left_") == front
                return [cosine(3, amplitude: front ? 0.8 : 0.5, phase: alternate ? .pi : 0)]
            }
            return []
        }
        if kind == "warden" {
            switch name {
            case "head": return [.init(3, amplitude: -0.42, frequency: 0.8662), .init(5, amplitude: 0.15, frequency: 0.8662)]
            case "body": return [cosine(3, amplitude: 0.35, frequency: 0.8662), .init(5, offset: -rest[5], amplitude: 0.05, frequency: 0.8662, absolute: true)]
            case "left_leg", "right_leg": return [cosine(3, amplitude: name == "left_leg" ? 0.5 : -0.5, frequency: 0.8662)]
            case "left_arm": return [cosine(3, amplitude: -0.4, frequency: 0.8662), fixed(5, 0)]
            case "right_arm": return [.init(3, offset: -rest[3], amplitude: -0.4, frequency: 0.8662, absolute: true), fixed(5, 0)]
            default: return []
            }
        }
        if kind == "strider" {
            if name == "body" {
                return [
                    .init(1, offset: 2 - rest[1], amplitude: -1, frequency: 1.5, phase: .pi / 2, absolute: true),
                    .init(5, offset: -rest[5], amplitude: 0.1, frequency: 1.5, absolute: true),
                ]
            }
            if name == "left_leg" || name == "right_leg" {
                let sign: Float = name == "left_leg" ? 1 : -1
                return [
                    .init(3, offset: -rest[3], amplitude: sign * 0.5, frequency: 0.75, absolute: true),
                    cosine(5, amplitude: sign * .pi / 72, frequency: 0.75),
                    .init(1, offset: 8 - rest[1], amplitude: -sign, frequency: 0.75, absolute: true),
                ]
            }
            let names = ["right_bottom_bristle", "right_middle_bristle", "right_top_bristle", "left_top_bristle", "left_middle_bristle", "left_bottom_bristle"]
            if let index = names.firstIndex(of: name) {
                let amplitudes: [Float] = [1.3, 1.2, 0.6, 0.6, 1.2, 1.3]
                return [.init(5, amplitude: -amplitudes[index] * 0.25, frequency: 1.5, phase: .pi / 2)]
            }
            return []
        }
        if kind == "turtle", name.hasSuffix("_leg") {
            let front = name.contains("_front_")
            let alternate = name == "left_hind_leg" || name == "right_front_leg"
            return [cosine(front ? 5 : 3, amplitude: 0.5, frequency: 0.6662 * 0.6, phase: alternate ? .pi : 0)]
        }
        if quadrupeds.contains(kind) || ["cat", "ocelot", "ravager", "hoglin", "zoglin"].contains(kind) {
            guard name.hasSuffix("_leg") else { return [] }
            let feline = kind == "cat" || kind == "ocelot"
            let alternate =
                feline || kind == "hoglin" || kind == "zoglin"
                ? name == "right_hind_leg" || name == "left_front_leg" : name == "left_hind_leg" || name == "right_front_leg"
            let frequency: Float = kind == "hoglin" || kind == "zoglin" ? 1 : 0.6662
            let amplitude: Float = kind == "ravager" ? 0.4 : feline ? 1 : kind == "hoglin" || kind == "zoglin" ? 1.2 : 1.4
            return [cosine(3, amplitude: amplitude, frequency: frequency, phase: alternate ? .pi : 0)]
        }
        if humanoids.contains(kind) || kind == "chicken" {
            let left = name.hasPrefix("left_")
            if name.hasSuffix("_leg") || name.hasSuffix("_pants") {
                if riding, RidingPose.affects(data) { return [] }
                return [cosine(3, amplitude: ["enderman", "villager", "wandering_trader", "witch"].contains(kind) ? 0.7 : 1.4, phase: left ? .pi : 0)]
            }
            if !EntityModelParts.isZombie(data), !EntityModelParts.isIllager(data),
                name.hasSuffix("_arm") || name.hasSuffix("_sleeve")
            {
                if kind == "enderman", EndermanPose.carrying(data) { return [] }
                if HumanoidPose.admiringArm(name, data: data) { return [] }
                let holding = HumanoidPose.itemArm(data, left: left)
                let amplitude: Float = kind == "enderman" || holding ? 0.5 : 1
                let seated: Float = riding && RidingPose.affects(data) ? -Float.pi / 5 * (kind == "enderman" || holding ? 0.5 : 1) : 0
                return [
                    .init(
                        3, offset: seated + (holding ? -Float.pi / 10 : 0) - rest[3], amplitude: amplitude,
                        frequency: 0.6662, phase: (left ? 0 : Float.pi) + .pi / 2, absolute: true)
                ]
            }
        }
        if kind == "iron_golem", name.hasSuffix("_leg") || name.hasSuffix("_arm") {
            let left = name.hasPrefix("left_")
            let arm = name.hasSuffix("_arm")
            let sign: Float = left == arm ? -1 : 1
            return [.init(3, offset: (arm ? -0.2 : 0) - rest[3], amplitude: sign * 1.5, frequency: 2 * .pi / 13, waveform: 2, absolute: true)]
        }
        if kind == "spider" || kind == "cave_spider", name.hasSuffix("_leg") {
            let left = name.hasPrefix("left_")
            let pair = name.contains("middle_hind") ? 1 : name.contains("middle_front") ? 2 : name.contains("front") ? 3 : 0
            let phases: [Float] = [0, .pi, .pi / 2, .pi * 1.5]
            let sign: Float = left ? 1 : -1
            return [
                .init(4, amplitude: 0.4 * sign, frequency: 0.6662 * 2, phase: phases[pair] + .pi / 2),
                .init(5, amplitude: -0.4 * sign, frequency: 0.6662, phase: phases[pair], waveform: 1),
            ]
        }
        if kind == "rabbit" {
            if name.hasSuffix("_haunch") || name.hasSuffix("_hind_foot") {
                return [
                    .init(
                        3, offset: (name.hasSuffix("_haunch") ? -21 * .pi / 180 : 0) - rest[3], amplitude: 50 * .pi / 180,
                        frequency: .pi / 20, waveform: 1, absolute: true)
                ]
            }
            if name.hasSuffix("_front_leg") {
                return [.init(3, offset: -11 * .pi / 180 - rest[3], amplitude: -40 * .pi / 180, frequency: .pi / 20, waveform: 1, absolute: true)]
            }
        }
        return []
    }
}
