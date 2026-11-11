import Foundation
import Synchronization

package final class LoadingProgress: Sendable {
    package enum Outcome: String, Sendable {
        case completed = "Loaded"
        case cancelled = "Cancelled"
        case failed = "Failed"
    }
    package struct Stage: Sendable {
        package let title: String
        package let seconds: Double
        package init(title: String, seconds: Double) {
            self.title = title
            self.seconds = seconds
        }
    }
    package struct Snapshot: Sendable {
        package let name: String
        package let startedAt: Double
        package var stageStartedAt: Double
        package var step: LoadingStep
        package var stages: [Stage] = []
        package var endedAt: Double?
        package var outcome: Outcome?
        package var estimate = WorkEstimate()
        package func elapsed(at now: Double) -> Double { max(0, (endedAt ?? now) - startedAt) }
        package func stageElapsed(at now: Double) -> Double { max(0, (endedAt ?? now) - stageStartedAt) }
        package var remaining: Double? { outcome == .completed ? 0 : estimate.remaining }
        package init(
            name: String, startedAt: Double, stageStartedAt: Double, step: LoadingStep, stages: [Stage] = [], endedAt: Double? = nil, outcome: Outcome? = nil,
            estimate: WorkEstimate = WorkEstimate()
        ) {
            self.name = name
            self.startedAt = startedAt
            self.stageStartedAt = stageStartedAt
            self.step = step
            self.stages = stages
            self.endedAt = endedAt
            self.outcome = outcome
            self.estimate = estimate
        }
    }
    private let state: Mutex<Snapshot>

    package init(name: String, step: LoadingStep, at now: Double = ProcessInfo.processInfo.systemUptime) {
        var value = Snapshot(name: name, startedAt: now, stageStartedAt: now, step: step)
        value.estimate.update(step, at: now)
        state = Mutex(value)
    }

    package var snapshot: Snapshot { state.withLock { $0 } }

    package func update(_ step: LoadingStep, at now: Double = ProcessInfo.processInfo.systemUptime) {
        state.withLock { value in
            guard value.endedAt == nil else { return }
            if value.step.title != step.title {
                value.stages.append(Stage(title: value.step.title, seconds: max(0, now - value.stageStartedAt)))
                value.stageStartedAt = now
            }
            value.estimate.update(step, at: now)
            value.step = step
        }
    }

    @discardableResult package func finish(_ outcome: Outcome, at now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        state.withLock { value in
            guard value.endedAt == nil else { return false }
            value.stages.append(Stage(title: value.step.title, seconds: max(0, now - value.stageStartedAt)))
            value.endedAt = now
            value.outcome = outcome
            return true
        }
    }
}

package struct WorkEstimate: Sendable {
    private var title = ""
    private var total: Int?
    private var completed = 0
    private var sampledAt = 0.0
    private var rate: Double?
    package private(set) var remaining: Double?

    package mutating func update(_ step: LoadingStep, at now: Double) {
        guard title == step.title, total == step.total, step.completed >= completed else {
            title = step.title
            total = step.total
            completed = step.completed
            sampledAt = now
            rate = nil
            remaining = nil
            return
        }
        guard let total, total > 0 else {
            remaining = nil
            return
        }
        if step.completed >= total {
            remaining = 0
            return
        }
        let elapsed = now - sampledAt
        let delta = step.completed - completed
        if elapsed >= 0.5, delta > 0 {
            let current = Double(delta) / elapsed
            rate = rate.map { $0 * 0.5 + current * 0.5 } ?? current
            completed = step.completed
            sampledAt = now
        }
        remaining = rate.map { Double(total - step.completed) / $0 }
    }
}
