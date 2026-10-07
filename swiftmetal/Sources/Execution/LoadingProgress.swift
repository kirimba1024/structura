import Foundation
import Synchronization

final class LoadingProgress: Sendable {
    enum Outcome: String, Sendable { case completed = "Loaded",cancelled = "Cancelled",failed = "Failed" }
    struct Stage: Sendable {
        let title: String
        let seconds: Double
    }
    struct Snapshot: Sendable {
        let name: String
        let startedAt: Double
        var stageStartedAt: Double
        var step: LoadingStep
        var stages: [Stage] = []
        var endedAt: Double?
        var outcome: Outcome?
        var estimate = WorkEstimate()
        func elapsed(at now: Double) -> Double { max(0,(endedAt ?? now)-startedAt) }
        func stageElapsed(at now: Double) -> Double { max(0,(endedAt ?? now)-stageStartedAt) }
        var remaining: Double? { outcome == .completed ? 0 : estimate.remaining }
    }
    private let state: Mutex<Snapshot>

    init(name: String,step: LoadingStep,at now: Double = ProcessInfo.processInfo.systemUptime) {
        var value = Snapshot(name: name,startedAt: now,stageStartedAt: now,step: step)
        value.estimate.update(step,at: now)
        state = Mutex(value)
    }

    var snapshot: Snapshot { state.withLock { $0 } }

    func update(_ step: LoadingStep,at now: Double = ProcessInfo.processInfo.systemUptime) {
        state.withLock { value in
            guard value.endedAt == nil else { return }
            if value.step.title != step.title {
                value.stages.append(Stage(title: value.step.title,seconds: max(0,now-value.stageStartedAt)))
                value.stageStartedAt = now
            }
            value.estimate.update(step,at: now)
            value.step = step
        }
    }

    @discardableResult func finish(_ outcome: Outcome,at now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        state.withLock { value in
            guard value.endedAt == nil else { return false }
            value.stages.append(Stage(title: value.step.title,seconds: max(0,now-value.stageStartedAt)))
            value.endedAt = now; value.outcome = outcome
            return true
        }
    }
}

struct WorkEstimate: Sendable {
    private var title = ""
    private var total: Int?
    private var completed = 0
    private var sampledAt = 0.0
    private var rate: Double?
    private(set) var remaining: Double?

    mutating func update(_ step: LoadingStep,at now: Double) {
        guard title == step.title,total == step.total,step.completed >= completed else {
            title = step.title; total = step.total; completed = step.completed; sampledAt = now
            rate = nil; remaining = nil
            return
        }
        guard let total,total > 0 else { remaining = nil; return }
        if step.completed >= total { remaining = 0; return }
        let elapsed = now-sampledAt,delta = step.completed-completed
        if elapsed >= 0.5,delta > 0 {
            let current = Double(delta)/elapsed
            rate = rate.map { $0*0.5+current*0.5 } ?? current
            completed = step.completed; sampledAt = now
        }
        remaining = rate.map { Double(total-step.completed)/$0 }
    }
}
