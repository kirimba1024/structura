import Foundation
import Synchronization

package struct MainThreadActivity: Codable, Sendable, Equatable {
    package let command: String
    package let screen: String
    package let revision: UInt64?
    package init(command: String, screen: String, revision: UInt64? = nil) {
        self.command = String(command.prefix(64))
        self.screen = String(screen.prefix(32))
        self.revision = revision
    }
}

package struct MainThreadStall: Codable, Sendable, Equatable {
    package let milliseconds: Double
    package let activity: MainThreadActivity
    package var isIssue: Bool { milliseconds >= 1000 }
    package init(milliseconds: Double, activity: MainThreadActivity) {
        self.milliseconds = milliseconds
        self.activity = activity
    }
}

package struct MainThreadStatistics: Codable, Sendable {
    package let active: Int
    package let samples: Int
    package let over100: Int
    package let over250: Int
    package let over1000: Int
    package let maximumMilliseconds: Double
    package let p50Milliseconds: Double?
    package let p95Milliseconds: Double?
    package let p99Milliseconds: Double?
    package let droppedActivities: Int
    package let recent: [MainThreadStall]
}

package final class MainThreadHeartbeat: Sendable {
    package static let eventCapacity = 32
    private struct Pulse {
        let id: UUID
        let scope: UUID
        let activity: MainThreadActivity
        let sent: UInt64
    }
    private struct State {
        var activities: [(UUID, MainThreadActivity)] = []
        var timer: (any DispatchSourceTimer)?
        var pending: Pulse?
        var delivery: UUID?
        var samples = 0
        var over100 = 0
        var over250 = 0
        var over1000 = 0
        var maximum = 0.0
        var dropped = 0
        var latencies = MetricWindow()
        var recent: [MainThreadStall] = []
    }
    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "Structura main-thread heartbeat", qos: .utility)
    private let automaticSampling: Bool
    private let now: @Sendable () -> UInt64
    private let deliver: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let record: @Sendable (MainThreadStall) -> Void

    package init(
        automaticSampling: Bool = true, now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        deliver: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
        record: @escaping @Sendable (MainThreadStall) -> Void = { _ in }
    ) {
        self.automaticSampling = automaticSampling
        self.now = now
        self.deliver = deliver
        self.record = record
    }

    package var statistics: MainThreadStatistics {
        state.withLock { value in
            let sorted = value.latencies.values.sorted()
            func percentile(_ quantile: Double) -> Double? {
                sorted.isEmpty ? nil : sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * quantile))]
            }
            return MainThreadStatistics(
                active: value.activities.count, samples: value.samples, over100: value.over100, over250: value.over250,
                over1000: value.over1000, maximumMilliseconds: value.maximum, p50Milliseconds: percentile(0.5), p95Milliseconds: percentile(0.95),
                p99Milliseconds: sorted.count >= 1000 ? percentile(0.99) : nil, droppedActivities: value.dropped, recent: value.recent)
        }
    }

    @discardableResult package func begin(_ activity: MainThreadActivity) -> UUID? {
        let id = UUID()
        let started = state.withLock { value -> Bool? in
            guard value.activities.count < 64 else {
                value.dropped += 1
                return nil
            }
            let first = value.activities.isEmpty
            value.activities.append((id, activity))
            if first, automaticSampling {
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50), leeway: .milliseconds(5))
                timer.setEventHandler { [weak self] in self?.sample() }
                value.timer = timer
                timer.resume()
            }
            return first
        }
        guard let started else { return nil }
        if started { sample() }
        return id
    }

    package func end(_ id: UUID?) {
        guard let id else { return }
        let time = now()
        let event = state.withLock { value -> MainThreadStall? in
            guard let index = value.activities.firstIndex(where: { $0.0 == id }) else { return nil }
            value.activities.remove(at: index)
            var event: MainThreadStall?
            if let pulse = value.pending, pulse.scope == id || value.activities.isEmpty {
                value.pending = nil
                event = Self.receive(pulse, at: time, state: &value)
            }
            if value.activities.isEmpty {
                value.timer?.cancel()
                value.timer = nil
            }
            return event
        }
        if let event { record(event) }
    }

    package func update(_ id: UUID, activity: MainThreadActivity) {
        state.withLock { value in
            guard let index = value.activities.firstIndex(where: { $0.0 == id }) else { return }
            value.activities[index].1 = activity
        }
    }

    package func sample() {
        let time = now()
        let pulse = state.withLock { value -> Pulse? in
            guard value.pending == nil, let (scope, activity) = value.activities.last else { return nil }
            let pulse = Pulse(id: UUID(), scope: scope, activity: activity, sent: time)
            value.pending = pulse
            guard value.delivery == nil else { return nil }
            value.delivery = pulse.id
            return pulse
        }
        guard let pulse else { return }
        enqueue(pulse)
    }

    private func enqueue(_ pulse: Pulse) { deliver { [weak self] in self?.acknowledge(pulse.id) } }

    private func acknowledge(_ id: UUID) {
        let time = now()
        let (event, next) = state.withLock { value -> (MainThreadStall?, Pulse?) in
            guard value.delivery == id else { return (nil, nil) }
            value.delivery = nil
            guard let pulse = value.pending else { return (nil, nil) }
            guard pulse.id == id else {
                value.delivery = pulse.id
                return (nil, pulse)
            }
            value.pending = nil
            return (Self.receive(pulse, at: time, state: &value), nil)
        }
        if let event { record(event) }
        if let next { enqueue(next) }
    }

    private static func receive(_ pulse: Pulse, at time: UInt64, state: inout State) -> MainThreadStall? {
        guard time >= pulse.sent else { return nil }
        let elapsed = Double(time - pulse.sent) / 1_000_000
        state.samples += 1
        state.maximum = max(state.maximum, elapsed)
        state.latencies.append(elapsed)
        guard elapsed >= 100 else { return nil }
        state.over100 += 1
        if elapsed >= 250 { state.over250 += 1 }
        if elapsed >= 1000 { state.over1000 += 1 }
        let event = MainThreadStall(milliseconds: elapsed, activity: pulse.activity)
        state.recent.append(event)
        if state.recent.count > eventCapacity { state.recent.removeFirst(state.recent.count - eventCapacity) }
        return event
    }

    deinit { state.withLock { $0.timer?.cancel() } }
}
