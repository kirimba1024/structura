import Foundation

package struct EntityAnimationID: RawRepresentable, Hashable, Sendable {
    package let rawValue: String
    package init(rawValue: String) { self.rawValue = rawValue }
    package static let still = Self(rawValue: "still")
    package static let idle = Self(rawValue: "idle")
    package static let walk = Self(rawValue: "walk")
    package static let hurt = Self(rawValue: "hurt")
    package static let death = Self(rawValue: "death")
    package var title: String {
        switch rawValue {
        case "standup": "Stand up"
        case "idle_water": "Idle in water"
        case "longsniff": "Long sniff"
        case "sniffsniff": "Sniff"
        default: rawValue.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

package struct EntityAnimationDefinition: Decodable, Hashable, Sendable {
    package struct Keyframe: Decodable, Hashable, Sendable {
        package let time: Float
        package let value: [Float]
        package let interpolation: Int
        package init(time: Float, value: [Float], interpolation: Int = 0) {
            self.time = time
            self.value = value
            self.interpolation = interpolation
        }
        package var valid: Bool {
            time.isFinite && time >= 0 && value.count == 3 && value.allSatisfy { $0.isFinite && abs($0) <= 65_536 }
                && (0...1).contains(interpolation)
        }
    }

    package struct Channel: Decodable, Hashable, Sendable {
        package let target: Int
        package let frames: [Keyframe]
        package init(target: Int, frames: [Keyframe]) {
            self.target = target
            self.frames = frames
        }
        package var valid: Bool {
            (0...2).contains(target) && !frames.isEmpty && frames.count <= 1024 && frames.allSatisfy(\.valid)
                && zip(frames, frames.dropFirst()).allSatisfy { $0.time <= $1.time }
        }
    }

    package let length: Double
    package let looping: Bool
    package let bones: [String: [Channel]]
    package init(length: Double, looping: Bool, bones: [String: [Channel]]) {
        self.length = length
        self.looping = looping
        self.bones = bones
    }
    package var valid: Bool {
        length.isFinite && length >= 0 && length <= 120 && !bones.isEmpty && bones.count <= 128
            && bones.values.allSatisfy { !$0.isEmpty && $0.count <= 9 && $0.allSatisfy(\.valid) }
    }
}

package struct EntityAnimationTrack: Hashable, Sendable {
    package let length: Double
    package let looping: Bool
    package let channels: [EntityAnimationDefinition.Channel]
    package init(length: Double, looping: Bool, channels: [EntityAnimationDefinition.Channel]) {
        self.length = length
        self.looping = looping
        self.channels = channels
    }
    package var valid: Bool {
        length.isFinite && length >= 0 && length <= 120 && channels.allSatisfy(\.valid)
    }
}
