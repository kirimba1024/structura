import Observation
import QuartzCore

@Observable @MainActor final class EffectPlayback {
    private(set) var paused = false
    private var elapsed = 0.0
    private var started: Double
    struct HistoryState: Equatable {
        let paused: Bool
        let elapsed: Double
    }
    var historyState: HistoryState { HistoryState(paused: paused, elapsed: elapsed) }
    func restoreHistory(_ value: HistoryState) {
        paused = value.paused
        elapsed = value.elapsed
        started = CACurrentMediaTime()
    }

    init(at time: Double = CACurrentMediaTime()) { started = time }
    func time(at time: Double = CACurrentMediaTime()) -> Double { elapsed + (paused ? 0 : max(0, time - started)) }
    func toggle(at time: Double = CACurrentMediaTime()) {
        elapsed = self.time(at: time)
        started = time
        paused.toggle()
    }
    func restart(at time: Double = CACurrentMediaTime()) {
        elapsed = 0
        started = time
    }
}
