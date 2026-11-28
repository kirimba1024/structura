import Foundation
import WorldModel
import simd

package enum EntityMotion {
    package static func color(_ motion: EntityPartMotion, at time: Double, clip: EntityAnimationID = .idle, clipTime: Double? = nil) -> UInt32? {
        guard motion.billboard?.color == .experienceOrb else { return nil }
        guard clip == .idle else { return ExperienceOrbModel.restTint }
        let ticks = Float((clipTime ?? time) * 20)
        return ticks.isFinite ? ExperienceOrbModel.tint(at: ticks) : ExperienceOrbModel.restTint
    }

    package static func sample(
        _ motion: EntityPartMotion, at time: Double, clip: EntityAnimationID = .idle, clipTime: Double? = nil, forward: SIMD3<Float>? = nil,
        parentYaw: Float = 0
    ) -> EntityPartTransform {
        if let billboard = motion.billboard {
            let fixed = orientation(billboard)
            let facing = orientation(billboard, forward: forward, parentYaw: parentYaw)
            return EntityPartTransform(motion.placement.matrix * simd_float4x4(facing * fixed.inverse) * motion.inversePlacement.matrix)
        }
        guard time.isFinite else { return .identity }
        if clip == .still || clip == .hurt, motion.visibleAtRest { return .identity }
        let ticks = time * 20 + motion.phaseTicks
        guard ticks.isFinite else { return .identity }
        var result = matrix_identity_float4x4
        let position = clipTime ?? time
        guard position.isFinite else { return .identity }
        for joint in motion.joints {
            if let component = EndCrystalModel.component(joint.program), clip != .still, clip != .hurt {
                let age = Float((clip == .idle ? time : position) * 20 + motion.phaseTicks)
                guard age.isFinite else { return .identity }
                result *= EndCrystalModel.transforms(at: age)[component] * EndCrystalModel.transforms(at: 0)[component].inverse
                continue
            }
            if case .dragon(let part, let sitting) = joint.program, clip == .idle {
                let flap = Float(position / DragonModel.period(phase: sitting ? 5 : 0))
                guard flap.isFinite else { return .identity }
                let pose = DragonPose(flap: flap, sitting: sitting).parameters(joint.animationRest, part: part)
                result *= joint.parent.matrix * EntityPartTransform.local(pose) * joint.inverseRest.matrix
                continue
            }
            let track = clip == .still || clip == .hurt ? nil : joint.clips[clip.rawValue]
            let channels =
                clip == .still || clip == .hurt
                ? [] : (clip == .walk || clip.rawValue == "swim") && track == nil && !joint.walk.isEmpty ? joint.walk : joint.channels
            if channels.isEmpty, track == nil, joint.visibility == nil, joint.program == nil { continue }
            let rest = joint.animationRest
            var translation = track == nil || clip == .idle ? joint.translation : SIMD3(rest[0], rest[1], rest[2])
            var rotation = track == nil || clip == .idle ? joint.rotation : SIMD3(rest[3], rest[4], rest[5])
            var scale = track == nil || clip == .idle ? joint.scale : SIMD3(rest[6], rest[7], rest[8])
            for channel in channels {
                let elapsed = clip == .idle ? ticks : time * 20
                let clock = channel.waveform == EntityPartMotion.Channel.tickSine ? floor(elapsed) : elapsed
                let angle = (clock * Double(channel.frequency) + Double(channel.phase)).truncatingRemainder(dividingBy: 2 * .pi)
                let positive = angle < 0 ? angle + 2 * .pi : angle
                let wave: Double
                switch channel.waveform {
                case 1: wave = abs(sin(angle))
                case 2: wave = (abs(positive / .pi - 1) - 0.5) * 2
                case 3: wave = angle
                case EntityPartMotion.Channel.squidPulse: wave = positive < .pi ? sin(positive * positive / .pi) : 0
                default: wave = sin(angle)
                }
                let delta = channel.offset + channel.amplitude * Float(wave)
                let component = channel.component
                let saved = component < 3 ? joint.translation[component] : component < 6 ? joint.rotation[component - 3] : joint.scale[component - 6]
                if component < 3 {
                    translation[component] = channel.absolute ? saved + delta : translation[component] + delta
                } else if component < 6 {
                    rotation[component - 3] = channel.absolute ? saved + delta : rotation[component - 3] + delta
                } else {
                    scale[component - 6] = channel.absolute ? saved + delta : scale[component - 6] + delta
                }
            }
            if clip != .still && clip != .hurt, joint.program == .witherTail {
                let clock = clip == .idle ? ticks : time * 20
                let angle = (0.065 + 0.05 * cos(Float(clock * 0.1))) * Float.pi
                translation.y = 6.9 + cos(angle) * 10
                translation.z = -0.5 + sin(angle) * 10
            }
            if clip == .walk, joint.program == .endermanLimb { rotation.x = min(0.4, max(-0.4, rotation.x)) }
            if let track {
                let keyframeTime =
                    clip == .idle && clipTime == nil && track.looping && track.length > 0
                    ? (position + motion.phaseTicks / 20).truncatingRemainder(dividingBy: track.length) : position
                EntityKeyframes.apply(
                    track, at: keyframeTime,
                    translation: &translation, rotation: &rotation, scale: &scale)
            }
            if let rule = joint.visibility, !visible(rule, saved: joint.savedVisible, clip: clip, time: position) { scale = .zero }
            result *= joint.parent.matrix * EntityPartTransform.local(translation: translation, rotation: rotation, scale: scale) * joint.inverseRest.matrix
        }
        let posed = motion.placement.matrix * result * motion.inversePlacement.matrix
        guard clip == .death, motion.deathAngle != 0, position >= 0.05 else { return EntityPartTransform(posed) }
        let angle = DeathPose.factor(Float(position * 20)) * motion.deathAngle
        var pivot = matrix_identity_float4x4
        pivot.columns.3.y = 24.016
        let rotation = pivot * simd_float4x4(simd_quatf(angle: angle, axis: SIMD3(0, 0, 1))) * pivot.inverse
        let basis = motion.root?.basis.matrix ?? motion.placement.matrix
        let inverse = motion.root?.inverseBasis.matrix ?? motion.inversePlacement.matrix
        let neutral = motion.root?.neutral.matrix ?? motion.placement.matrix
        return EntityPartTransform(basis * rotation * inverse * neutral * motion.inversePlacement.matrix * posed)
    }

    package static func orientation(_ billboard: EntityPartMotion.Billboard, forward: SIMD3<Float>? = nil, parentYaw: Float = 0) -> simd_quatf {
        var yaw = -billboard.yaw * .pi / 180
        var pitch = billboard.pitch * .pi / 180
        if let forward, simd_length_squared(forward) > 0, (0..<3).allSatisfy({ forward[$0].isFinite }) {
            let look = simd_normalize(forward)
            if billboard.mode == .vertical || billboard.mode == .center { yaw = .pi - atan2(-look.x, look.z) - parentYaw }
            if billboard.mode == .horizontal || billboard.mode == .center { pitch = asin(min(1, max(-1, look.y))) }
        }
        return simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))
    }

    private static func visible(_ rule: EntityPartMotion.Visibility, saved: Bool, clip: EntityAnimationID, time: Double) -> Bool {
        if clip == .still || clip == .hurt || clip == .death || clip == .idle { return saved }
        if rule == .frogCroak { return clip.rawValue == "croak" }
        let closed = clip.rawValue == "peek" || clip.rawValue == "roll_out" && time < 1.5 || clip.rawValue == "roll_up" && time >= 0.5
        return rule == .armadilloShell ? closed : !closed
    }

    package static func sample(
        _ motions: [EntityPartMotion], at time: Double, clip: EntityAnimationID = .idle, clipTime: Double? = nil, forward: SIMD3<Float>? = nil,
        parentYaw: Float = 0,
        into output: UnsafeMutableBufferPointer<EntityPartTransform>
    ) {
        precondition(output.count == motions.count)
        for index in motions.indices {
            output[index] = sample(motions[index], at: time, clip: clip, clipTime: clipTime, forward: forward, parentYaw: parentYaw)
        }
    }
}
