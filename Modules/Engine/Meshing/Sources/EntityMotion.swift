import Foundation
import WorldModel
import simd

package enum EntityMotion {
    package static func sample(_ motion: EntityPartMotion, at time: Double) -> EntityPartTransform {
        guard time.isFinite else { return .identity }
        let ticks = time * 20 + motion.phaseTicks
        guard ticks.isFinite else { return .identity }
        var result = matrix_identity_float4x4
        for joint in motion.joints {
            var translation = joint.translation
            var rotation = joint.rotation
            var scale = joint.scale
            for channel in joint.channels {
                let angle = (ticks * Double(channel.frequency) + Double(channel.phase)).truncatingRemainder(dividingBy: 2 * .pi)
                let delta = channel.offset + channel.amplitude * Float(sin(angle))
                if channel.component < 3 {
                    translation[channel.component] += delta
                } else if channel.component < 6 {
                    rotation[channel.component - 3] += delta
                } else {
                    scale[channel.component - 6] += delta
                }
            }
            result *= joint.parent.matrix * EntityPartTransform.local(translation: translation, rotation: rotation, scale: scale) * joint.inverseRest.matrix
        }
        return EntityPartTransform(motion.placement.matrix * result * motion.inversePlacement.matrix)
    }

    package static func sample(_ motions: [EntityPartMotion], at time: Double, into output: UnsafeMutableBufferPointer<EntityPartTransform>) {
        precondition(output.count == motions.count)
        for index in motions.indices { output[index] = sample(motions[index], at: time) }
    }
}
