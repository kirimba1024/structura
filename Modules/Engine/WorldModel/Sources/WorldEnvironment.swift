import Foundation

package struct WorldEnvironment: Equatable, Sendable {
    package let time: Int64?
    package let raining: Bool?
    package let thundering: Bool?
    package var dayTime: Int? { time.map { Int(($0 % 24000 + 24000) % 24000) } }
    package var moonPhase: Int { time.map { Int((($0 / 24000) % 8 + 8) % 8) } ?? 0 }

    package init(time: Int64?, raining: Bool?, thundering: Bool?) {
        self.time = time
        self.raining = raining
        self.thundering = thundering
    }
}
