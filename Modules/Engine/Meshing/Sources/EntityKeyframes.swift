import Foundation
import WorldModel
import simd

package enum EntityKeyframes {
    package static func sample(_ track: EntityAnimationTrack, at seconds: Double, rest: [Float]) -> [Float] {
        guard seconds.isFinite, rest.count == 9 else { return rest }
        var translation = SIMD3(rest[0], rest[1], rest[2])
        var rotation = SIMD3(rest[3], rest[4], rest[5])
        var scale = SIMD3(rest[6], rest[7], rest[8])
        apply(track, at: seconds, translation: &translation, rotation: &rotation, scale: &scale)
        return [translation.x, translation.y, translation.z, rotation.x, rotation.y, rotation.z, scale.x, scale.y, scale.z]
    }

    package static func apply(
        _ track: EntityAnimationTrack, at seconds: Double, translation: inout SIMD3<Float>, rotation: inout SIMD3<Float>, scale: inout SIMD3<Float>
    ) {
        guard seconds.isFinite else { return }
        let milliseconds = (max(0, seconds) * 1000).rounded(.down)
        var time = Float(milliseconds / 1000)
        if track.looping, track.length > 0 { time.formTruncatingRemainder(dividingBy: Float(track.length)) }
        for channel in track.channels {
            let value = sample(channel, at: time)
            if channel.target == 0 { translation += value } else if channel.target == 1 { rotation += value } else { scale += value }
        }
    }

    package static func sample(_ channel: EntityAnimationDefinition.Channel, at time: Float) -> SIMD3<Float> {
        let frames = channel.frames
        guard !frames.isEmpty, time.isFinite else { return .zero }
        var lower = 0
        var upper = frames.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if time <= frames[middle].time { upper = middle } else { lower = middle + 1 }
        }
        let first = max(0, lower - 1)
        let second = min(frames.count - 1, first + 1)
        let span = frames[second].time - frames[first].time
        let fraction = second == first || span == 0 ? 0 : min(1, max(0, (time - frames[first].time) / span))
        func value(_ index: Int) -> SIMD3<Float> {
            let values = frames[min(frames.count - 1, max(0, index))].value
            return SIMD3(values[0], values[1], values[2])
        }
        let a = value(first)
        let b = value(second)
        guard frames[second].interpolation == 1 else { return a + (b - a) * fraction }
        let before = value(first - 1)
        let after = value(second + 1)
        let squared = fraction * fraction
        let cubed = squared * fraction
        return
            (a * 2 + (b - before) * fraction + (before * 2 - a * 5 + b * 4 - after) * squared
            + (-before + a * 3 - b * 3 + after) * cubed) * 0.5
    }
}
