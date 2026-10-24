import Foundation
import Observation
import QuartzCore

@MainActor @Observable final class ModelPlayback {
    enum Clip: String { case still,idle,hurt }
    private(set) var clip = Clip.still
    private(set) var paused = false
    private(set) var revision = 0
    private var started = CACurrentMediaTime()
    private var offset = 0.0
    static let hurtDuration = 0.5

    func select(_ clip: Clip,at now: Double = CACurrentMediaTime()) {
        self.clip = clip; paused = false; offset = 0; started = now; revision &+= 1
    }
    func toggle(at now: Double = CACurrentMediaTime()) {
        if clip == .hurt,time(at: now) >= Self.hurtDuration { select(.hurt,at: now); return }
        offset = time(at: now); started = now; paused.toggle(); revision &+= 1
    }
    func seek(_ value: Double,at now: Double = CACurrentMediaTime()) {
        guard value.isFinite else { return }
        offset = max(0,clip == .hurt ? min(Self.hurtDuration,value) : min(10,value))
        started = now; paused = true; revision &+= 1
    }
    func time(at now: Double = CACurrentMediaTime()) -> Double {
        let time = offset+(paused ? 0 : max(0,now-started))
        return clip == .still ? 0 : clip == .hurt ? min(Self.hurtDuration,time) : time
    }
    func hurtProgress(at now: Double = CACurrentMediaTime()) -> Float? {
        clip == .hurt ? Float(time(at: now)/Self.hurtDuration) : nil
    }
}
