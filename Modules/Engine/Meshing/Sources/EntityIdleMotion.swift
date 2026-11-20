import Formats
import Foundation
import WorldModel
import simd

enum EntityIdleMotion {
    static let approximateKinds: Set<String> = ["squid", "glow_squid", "witch"]
    static let squidPeriodTicks: Float = 48
    static let witchNoseSpeed: Float = 0.05
    static let kinds: Set<String> = Set([
        "blaze", "ghast", "cod", "tropical_fish", "salmon", "tadpole", "pufferfish", "enderman", "zombie", "husk", "drowned",
        "zombie_villager", "giant", "skeleton", "stray", "bogged", "wither_skeleton", "piglin", "piglin_brute", "zombified_piglin", "player",
        "allay", "vex", "bee", "breeze", "phantom", "silverfish", "endermite", "warden", "wither", "strider",
    ]).union(approximateKinds)

    static func supports(_ data: NBT) -> Bool {
        guard let id = data["id"]?.text, id.hasPrefix("minecraft:") else { return false }
        if id == "minecraft:bee" {
            guard case .success(let state) = beeState(data) else { return false }
            return !state.resting
        }
        if id == "minecraft:enderman" { return !EndermanPose.carrying(data) }
        return kinds.contains(String(id.dropFirst(10)))
            || id == "minecraft:fox" && (data["Sleeping"]?.integer == 1 || data["Crouching"]?.integer == 1)
    }

    static func append(
        parent: simd_float4x4, rest: [Float], name: String, data: NBT, inherited: EntityPartMotion?,
        animations: [String: EntityAnimationDefinition] = [:], animationRest: [Float]? = nil, bone: String? = nil, supportsReaction: Bool = true,
        riding: Bool = false
    ) -> EntityPartMotion? {
        guard let id = data["id"]?.text, id.hasPrefix("minecraft:"), !LivingRootPose.dying(data), LivingRootPose.sleepingPosition(data) == nil else {
            return inherited
        }
        let kind = String(id.dropFirst(10))
        let channels = channels(name: name, data: data, rest: rest)
        let walking = EntityWalkMotion.channels(name: name, data: data, rest: rest, riding: riding)
        let combined = walking.isEmpty ? [] : channels + walking
        let walk = combined.filter(\.absolute) + combined.filter { !$0.absolute }
        let clips = animations.mapValues { definition in
            EntityAnimationTrack(length: definition.length, looping: definition.looping, channels: definition.bones[bone ?? name] ?? [])
        }
        let reaction = supportsReaction && name.isEmpty && kind != "armor_stand"
        guard reaction || !channels.isEmpty || !walk.isEmpty || !clips.isEmpty else { return inherited }
        let joint = EntityPartMotion.Joint(
            parent: parent, rest: rest, channels: channels, walk: walk, clips: clips, animationRest: animationRest,
            program: kind == "wither" && name == "tail"
                ? .witherTail : kind == "enderman" && (name.hasSuffix("_leg") || name.hasSuffix("_arm") && !EndermanPose.carrying(data)) ? .endermanLimb : nil)
        if let inherited { return inherited.appending(joint) }
        let angle: Float = ["squid", "glow_squid"].contains(kind) ? 0 : ["spider", "cave_spider", "silverfish", "endermite"].contains(kind) ? .pi : .pi / 2
        return EntityPartMotion(joints: [joint], phaseTicks: phase(data), deathAngle: reaction ? angle : 0)
    }

    static func phase(_ data: NBT) -> Double {
        guard let identity = EntityIdentity(data) else { return 0 }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for word in identity.words { hash = (hash ^ UInt64(UInt32(bitPattern: word))) &* 1_099_511_628_211 }
        return Double(hash % 1_000_003) / 1000
    }

    static func limitation(_ data: NBT) -> String? {
        guard data["id"]?.text == "minecraft:bee", case .failure(let error) = beeState(data) else { return nil }
        return error.localizedDescription
    }

    private static func beeState(_ data: NBT) -> Result<(resting: Bool, angry: Bool), WorldError> {
        var grounded = false
        if let saved = data["OnGround"] {
            guard let value = saved.integer, (0...1).contains(value) else {
                return .failure(.invalid("Bee idle is unavailable for invalid OnGround. Expected 0 or 1. The saved data is preserved."))
            }
            grounded = value == 1
        }
        var resting = grounded
        if resting, let motion = data["Motion"] {
            guard case .list(let type, let items) = motion, type == 6, items.count == 3 else {
                return .failure(.invalid("Bee idle is unavailable for invalid Motion. Expected three finite doubles. The saved data is preserved."))
            }
            let values = motion.items.compactMap(\.number)
            guard values.count == 3, values.allSatisfy(\.isFinite) else {
                return .failure(.invalid("Bee idle is unavailable for invalid Motion. Expected three finite doubles. The saved data is preserved."))
            }
            resting = values.reduce(0) { $0 + $1 * $1 } < 0.0000001
        }
        var anger = 0
        if let saved = data["AngerTime"] {
            guard let value = saved.integer, (Int(Int32.min)...Int(Int32.max)).contains(value) else {
                return .failure(.invalid("Bee idle is unavailable for invalid AngerTime. Expected a 32-bit integer. The saved data is preserved."))
            }
            anger = value
        }
        return .success((resting, anger > 0))
    }

    private static func channels(name: String, data: NBT, rest: [Float]) -> [EntityPartMotion.Channel] {
        guard let id = data["id"]?.text, id.hasPrefix("minecraft:"), !LivingRootPose.dying(data), LivingRootPose.sleepingPosition(data) == nil else {
            return []
        }
        let kind = String(id.dropFirst(10))
        func wave(_ component: Int, constant: Float = 0, amplitude: Float, frequency: Float, phase: Float = 0) -> EntityPartMotion.Channel {
            .init(component, offset: constant - rest[component], amplitude: amplitude, frequency: frequency, phase: phase, absolute: true)
        }
        switch kind {
        case "witch":
            guard name == "nose" else { return [] }
            let item = EntityEquipment(data).hands.first
            let holding = item?["id"]?.text?.isEmpty == false && HumanoidPose.hasItem(item)
            return [
                wave(1, constant: holding ? 1 : -2, amplitude: 0, frequency: 0),
                wave(2, constant: holding ? -1.5 : 0, amplitude: 0, frequency: 0),
                .init(
                    3, offset: (holding ? -0.9 : 0) - rest[3], amplitude: holding ? 0 : 4.5 * .pi / 180, frequency: witchNoseSpeed,
                    waveform: EntityPartMotion.Channel.tickSine, absolute: true),
                .init(
                    5, offset: -rest[5], amplitude: 2.5 * .pi / 180, frequency: witchNoseSpeed, phase: .pi / 2,
                    waveform: EntityPartMotion.Channel.tickSine, absolute: true),
            ]
        case "squid", "glow_squid":
            guard name.hasPrefix("tentacle"), let index = Int(name.dropFirst(8)), (0..<8).contains(index) else { return [] }
            return [
                .init(
                    3, offset: -rest[3], amplitude: .pi / 4, frequency: 2 * .pi / squidPeriodTicks, waveform: EntityPartMotion.Channel.squidPulse,
                    absolute: true)
            ]
        case "fox":
            if name == "head", data["Sleeping"]?.integer == 1 { return [wave(5, amplitude: 1 / 22, frequency: 0.027, phase: .pi / 2)] }
            guard data["Crouching"]?.integer == 1 else { return [] }
            if name == "body" { return [wave(4, amplitude: 0.01, frequency: 1, phase: .pi / 2)] }
            if name.hasSuffix("_leg") { return [wave(5, amplitude: name.contains("_hind_") ? 0.01 : 0.005, frequency: 1, phase: .pi / 2)] }
            return []
        case "breeze":
            let frequency: Float = -.pi * 0.1
            switch name {
            case "head": return [wave(1, constant: 4, amplitude: 0.25, frequency: frequency, phase: .pi / 2)]
            case "wind_top": return [wave(0, amplitude: 0.6, frequency: frequency, phase: .pi / 2), wave(2, amplitude: 0.6, frequency: frequency)]
            case "wind_mid": return [wave(0, amplitude: 0.4, frequency: frequency), wave(2, amplitude: 0.8, frequency: frequency, phase: .pi / 2)]
            case "wind_bottom": return [wave(0, amplitude: -0.25, frequency: frequency, phase: .pi / 2), wave(2, amplitude: -0.25, frequency: frequency)]
            case "rods": return [.init(4, offset: -rest[4], amplitude: 1, frequency: .pi * 0.1, waveform: 3, absolute: true)]
            default: return []
            }
        case "phantom":
            let frequency: Float = 7.448451 * .pi / 180
            if name.contains("wing") { return [wave(5, amplitude: (name.hasPrefix("left") ? 16 : -16) * .pi / 180, frequency: frequency, phase: .pi / 2)] }
            if name == "tail_base" || name == "tail_tip" {
                return [wave(3, constant: -5 * .pi / 180, amplitude: -5 * .pi / 180, frequency: frequency * 2, phase: .pi / 2)]
            }
            return []
        case "silverfish", "endermite":
            let index =
                name.hasPrefix("segment")
                ? Int(name.dropFirst(7))
                : kind == "silverfish" && name.hasPrefix("layer") ? Int(name.dropFirst(5)).flatMap { (0..<3).contains($0) ? [2, 4, 1][$0] : nil } : nil
            guard let index else { return [] }
            let distance = Float(abs(index - 2))
            let phase = Float(index) * .pi * 0.15
            var result = [wave(4, amplitude: .pi * (kind == "silverfish" ? 0.05 : 0.01) * (1 + distance), frequency: 0.9, phase: phase + .pi / 2)]
            if name != "layer0" { result.append(wave(0, amplitude: .pi * (kind == "silverfish" ? 0.2 : 0.1) * distance, frequency: 0.9, phase: phase)) }
            return result
        case "warden":
            if name == "head" { return [wave(3, amplitude: 0.06, frequency: 0.1), wave(5, amplitude: 0.06, frequency: 0.1, phase: .pi / 2)] }
            if name == "body" { return [wave(3, amplitude: 0.025, frequency: 0.1, phase: .pi / 2), wave(5, amplitude: 0.025, frequency: 0.1)] }
            return []
        case "wither":
            if name == "ribcage" { return [wave(3, constant: 0.065 * .pi, amplitude: 0.05 * .pi, frequency: 0.1, phase: .pi / 2)] }
            if name == "tail" { return [wave(3, constant: 0.265 * .pi, amplitude: 0.1 * .pi, frequency: 0.1, phase: .pi / 2)] }
            return []
        case "allay":
            if name == "root" { return [wave(1, constant: rest[1], amplitude: 0.25, frequency: 9 * .pi / 180, phase: .pi / 2)] }
            if name.hasSuffix("_wing") {
                let sign: Float = name.hasPrefix("left") ? 1 : -1
                return [
                    wave(3, constant: 0.43633232, amplitude: 0, frequency: 0),
                    wave(4, constant: sign * .pi / 4, amplitude: -sign * .pi * 0.15, frequency: 20 * .pi / 180, phase: .pi / 2),
                ]
            }
            if name.hasSuffix("_arm") {
                let sign: Float = name.hasPrefix("left") ? -1 : 1
                return [wave(5, constant: sign * 0.43633232, amplitude: -sign * .pi * 0.075, frequency: 9 * .pi / 180, phase: 2 * .pi)]
            }
            return []
        case "vex":
            if name == "body" { return [wave(3, constant: 0.15707964, amplitude: 0, frequency: 0)] }
            if name.hasSuffix("_arm") {
                let sign: Float = name.hasPrefix("left") ? -1 : 1
                return [wave(5, constant: sign * 0.62831855, amplitude: sign * 0.1, frequency: 5.5 * .pi / 180, phase: .pi / 2)]
            }
            if name.hasSuffix("_wing") {
                let sign: Float = name.hasPrefix("left") ? 1 : -1
                return [
                    wave(3, constant: 0.47123888, amplitude: 0, frequency: 0), wave(5, constant: -sign * 0.47123888, amplitude: 0, frequency: 0),
                    wave(4, constant: sign * 1.0995574, amplitude: sign * 16.2 * .pi / 180, frequency: 45.836624 * .pi / 180, phase: .pi / 2),
                ]
            }
            return []
        case "bee":
            guard case .success(let state) = beeState(data), !state.resting else { return [] }
            if state.angry && ["front_legs", "middle_legs", "back_legs"].contains(name) {
                return [wave(3, constant: .pi / 4, amplitude: 0, frequency: 0)]
            }
            if state.angry && name != "left_wing" && name != "right_wing" { return [] }
            switch name {
            case "bone":
                return [
                    wave(1, constant: 19, amplitude: -0.9, frequency: 0.18, phase: .pi / 2),
                    wave(3, constant: 0.1, amplitude: .pi * 0.025, frequency: 0.18, phase: .pi / 2),
                ]
            case "left_wing", "right_wing":
                return [
                    wave(4, amplitude: 0, frequency: 0),
                    wave(5, amplitude: (name == "left_wing" ? -1 : 1) * .pi * 0.15, frequency: 120.32113 * .pi / 180, phase: .pi / 2),
                ]
            case "left_antenna", "right_antenna": return [wave(3, amplitude: .pi * 0.03, frequency: 0.18, phase: .pi / 2)]
            case "front_legs": return [wave(3, constant: .pi / 8, amplitude: -.pi * 0.1, frequency: 0.18, phase: .pi / 2)]
            case "middle_legs": return [wave(3, constant: .pi / 4, amplitude: 0, frequency: 0)]
            case "back_legs": return [wave(3, constant: .pi / 4, amplitude: -.pi * 0.05, frequency: 0.18, phase: .pi / 2)]
            default: return []
            }
        case "strider":
            if name == "body" { return [wave(1, constant: 2, amplitude: 0, frequency: 0)] }
            let names = ["right_bottom_bristle", "right_middle_bristle", "right_top_bristle", "left_top_bristle", "left_middle_bristle", "left_bottom_bristle"]
            guard let index = names.firstIndex(of: name) else { return [] }
            let speeds: [Float] = [-0.4, 0.2, 0.4, 0.4, 0.2, -0.4]
            let amplitudes: [Float] = [0.05, 0.1, 0.1, 0.1, 0.1, 0.05]
            return [wave(5, constant: rest[5], amplitude: amplitudes[index], frequency: speeds[index])]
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
            let sign: Float = name.hasPrefix("left") ? -1 : 1
            return [
                .init(3, amplitude: sign * 0.025, frequency: 0.067),
                wave(5, constant: sign * 0.05, amplitude: sign * 0.05, frequency: 0.09, phase: .pi / 2),
            ]
        case "zombie", "husk", "drowned", "zombie_villager", "giant", "skeleton", "stray", "bogged", "wither_skeleton", "piglin", "piglin_brute",
            "zombified_piglin", "player":
            if ["piglin", "piglin_brute", "zombified_piglin"].contains(kind), name == "left_ear" || name == "right_ear" {
                let left = name == "left_ear"
                return [wave(5, constant: left ? -.pi / 6 : .pi / 6, amplitude: left ? -0.08 : 0.08, frequency: left ? 0.12 : 0.1, phase: .pi / 2)]
            }
            guard ["left_arm", "right_arm", "left_sleeve", "right_sleeve"].contains(name), !EndermanPose.carrying(data) else { return [] }
            let sign: Float = name.hasPrefix("left") ? -1 : 1
            let lateral = wave(5, constant: sign * 0.05, amplitude: sign * 0.05, frequency: 0.09, phase: .pi / 2)
            if HumanoidPose.admiringArm(name, data: data) { return [lateral] }
            return [
                .init(3, amplitude: sign * 0.05, frequency: 0.067), lateral,
            ]
        default: return []
        }
    }
}
