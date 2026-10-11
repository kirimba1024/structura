import Foundation
import Synchronization

package enum WorkPriority: Int, CaseIterable, Sendable {
    case interactive,foreground,maintenance
    package var limit: Int { switch self { case .interactive: 2; case .foreground: 6; case .maintenance: 1 } }
    package var quality: DispatchQoS { switch self { case .interactive: .userInitiated; case .foreground: .userInitiated; case .maintenance: .utility } }
}

package final class WorkScheduler: Sendable {
    package struct Statistics: Sendable {
        package let running: Int
        package let waiting: Int
        package init(running: Int, waiting: Int) {
            self.running = running
            self.waiting = waiting
        }
    }
    package typealias Profile = @Sendable (String,@Sendable () -> WorkOutcome) -> WorkOutcome
    private struct Scheduled: Sendable {
        let client: UUID
        let priority: WorkPriority
        let job: Job
        let name: String
        let profile: Profile?
    }
    private struct Job: Sendable {
        let id: UUID
        let queuedAt: Double?
        let profile: Bool
        let execute: @Sendable () -> WorkOutcome
    }
    private struct Client {
        let priority: WorkPriority
        let limit: Int
        let category: Int
        var running = 0
        var retired = false
        var waiting: [Job] = []
        var runningIDs = Set<UUID>()
    }
    private struct State {
        var clients: [UUID: Client] = [:]
        var order: [UUID] = []
        var running = 0
        var waiting = 0
        var lanes = [Int](repeating: 0,count: WorkPriority.allCases.count)
        var turn = 0
        var mode = DiagnosticMode.normal
        var metrics: [WorkMetrics] = []
        var categoryIndices: [String: Int] = [:]
        var cancellationTimes: [UUID:Double] = [:]
        var profileUntil = 0.0
        var profileJobsRemaining = 0
        var profile: Profile?
    }
    package static let shared = WorkScheduler()
    package static let concurrency = 8
    package static let categoryLimit = 64
    private let state = Mutex(State())
    private let queues = WorkPriority.allCases.map { DispatchQueue(label: "Structura work \($0)",qos: $0.quality,attributes: .concurrent) }
    private let turns: [WorkPriority] = [.interactive,.foreground,.interactive,.foreground,.maintenance]
    package var statistics: Statistics { state.withLock { Statistics(running: $0.running,waiting: $0.waiting) } }

    package init(mode: DiagnosticMode = .normal) { configure(mode) }

    package func configure(_ mode: DiagnosticMode,profile: Profile? = nil) {
        state.withLock {
            $0.mode = mode; $0.profile = profile
            $0.profileUntil = mode == .profile ? ProcessInfo.processInfo.systemUptime+60 : 0
            $0.profileJobsRemaining = mode == .profile ? 10_000 : 0
        }
    }

    package func report() -> WorkReport {
        state.withLock {
            WorkReport(mode: $0.mode,running: $0.running,waiting: $0.waiting,categoryLimit: Self.categoryLimit,
                timingSampleDenominator: 64,bucketUpperBoundsMilliseconds: WorkDuration.bounds,
                profileJobsRemaining: $0.profileJobsRemaining,profileActive: $0.mode == .profile && $0.profileJobsRemaining > 0 && ProcessInfo.processInfo.systemUptime < $0.profileUntil,categories: $0.metrics)
        }
    }

    package func register(name: String,limit: Int,priority: WorkPriority) -> UUID {
        let id = UUID()
        state.withLock {
            let name = String(name.prefix(128))
            let key = $0.metrics.count >= Self.categoryLimit-1 && $0.categoryIndices[name] == nil ? "Other work" : name
            let category: Int
            if let existing = $0.categoryIndices[key] { category = existing }
            else {
                category = $0.metrics.count
                $0.categoryIndices[key] = category; $0.metrics.append(WorkMetrics(name: key))
            }
            $0.clients[id] = Client(priority: priority,limit: limit,category: category); $0.order.append(id)
        }
        return id
    }

    package func retire(_ id: UUID) {
        state.withLock {
            guard var client = $0.clients[id] else { return }
            client.retired = true
            if client.running == 0 && client.waiting.isEmpty { $0.clients[id] = nil; $0.order.removeAll { $0 == id } }
            else { $0.clients[id] = client }
        }
    }

    package func outstanding(_ id: UUID) -> Int { state.withLock { ($0.clients[id]?.running ?? 0)+($0.clients[id]?.waiting.count ?? 0) } }

    package func enqueue(client: UUID,id: UUID,cancelled: @Sendable () -> Bool,execute: @escaping @Sendable () -> WorkOutcome) -> Bool {
        let accepted = state.withLock {
            guard let registered = $0.clients[client] else { return false }
            guard $0.waiting < 1024,!registered.retired,!cancelled() else {
                if $0.mode != .off { $0.metrics[registered.category].rejected += 1 }
                return false
            }
            let tracing = $0.mode == .profile && $0.profileJobsRemaining > 0
                && ProcessInfo.processInfo.systemUptime < $0.profileUntil
            if tracing { $0.profileJobsRemaining -= 1 }
            let sampled = $0.mode != .off && (tracing || id.uuid.0 & 63 == 0)
            let queuedAt = sampled ? ProcessInfo.processInfo.systemUptime : nil
            $0.clients[client]!.waiting.append(Job(id: id,queuedAt: queuedAt,profile: tracing,execute: execute)); $0.waiting += 1
            if $0.mode != .off {
                $0.metrics[registered.category].accepted += 1
                $0.metrics[registered.category].waitingPeak = max($0.metrics[registered.category].waitingPeak,$0.clients[client]!.waiting.count)
            }
            return true
        }
        if accepted { drain() }
        return accepted
    }

    package func cancel(client: UUID,id: UUID) {
        state.withLock {
            guard let index = $0.clients[client]?.waiting.firstIndex(where: { $0.id == id }) else {
                if $0.mode != .off,$0.clients[client]?.runningIDs.contains(id) == true,$0.cancellationTimes[id] == nil {
                    $0.cancellationTimes[id] = ProcessInfo.processInfo.systemUptime
                    $0.metrics[$0.clients[client]!.category].cancellationRequests += 1
                }
                return
            }
            if $0.mode != .off {
                $0.metrics[$0.clients[client]!.category].cancelled += 1
                $0.metrics[$0.clients[client]!.category].cancelledWhileWaiting += 1
            }
            $0.clients[client]!.waiting.remove(at: index); $0.waiting -= 1
        }
        drain()
    }

    private func drain() {
        let ready = state.withLock { value -> [Scheduled] in
            var ready: [Scheduled] = []
            while value.running < Self.concurrency {
                var found: (UUID,WorkPriority)?
                for offset in 0..<turns.count {
                    let priority = turns[(value.turn+offset)%turns.count]
                    guard value.lanes[priority.rawValue] < priority.limit else { continue }
                    if let id = value.order.first(where: { id in
                        guard let client = value.clients[id] else { return false }
                        return client.priority == priority && !client.retired && client.running < client.limit && !client.waiting.isEmpty
                    }) {
                        found = (id,priority); value.turn = (value.turn+offset+1)%turns.count
                        break
                    }
                }
                guard let (id,priority) = found else { break }
                let job = value.clients[id]!.waiting.removeFirst()
                if value.mode != .off { value.clients[id]!.runningIDs.insert(job.id) }
                value.clients[id]!.running += 1; value.running += 1; value.waiting -= 1; value.lanes[priority.rawValue] += 1
                value.order.removeAll { $0 == id }; value.order.append(id)
                let category = value.clients[id]!.category
                if value.mode != .off {
                    value.metrics[category].started += 1
                    if job.profile { value.metrics[category].profileSamples += 1 }
                }
                ready.append(Scheduled(client: id,priority: priority,job: job,name: value.metrics[category].name,profile: job.profile ? value.profile : nil))
            }
            return ready
        }
        for scheduled in ready {
            queues[scheduled.priority.rawValue].async {
                let job = scheduled.job
                let started = job.queuedAt.map { _ in ProcessInfo.processInfo.systemUptime }
                let outcome = scheduled.profile.map { $0(scheduled.name,job.execute) } ?? job.execute()
                let finished = started.map { _ in ProcessInfo.processInfo.systemUptime }
                self.finished(scheduled.client,job: job.id,priority: scheduled.priority,outcome: outcome,queuedAt: job.queuedAt,started: started,finished: finished)
            }
        }
    }

    private func finished(_ id: UUID,job: UUID,priority: WorkPriority,outcome: WorkOutcome,queuedAt: Double?,started: Double?,finished: Double?) {
        state.withLock {
            if $0.mode != .off {
                let category = $0.clients[id]!.category
                if let cancelled = $0.cancellationTimes.removeValue(forKey: job) {
                    $0.metrics[category].cancellationRelease.record((ProcessInfo.processInfo.systemUptime-cancelled)*1000)
                }
                switch outcome {
                case .completed: $0.metrics[category].completed += 1
                case .failed: $0.metrics[category].failed += 1
                case .cancelled: $0.metrics[category].cancelled += 1
                }
                if let queuedAt,let started,let finished {
                    $0.metrics[category].queue.record((started-queuedAt)*1000)
                    $0.metrics[category].execution.record((finished-started)*1000)
                }
            }
            $0.clients[id]!.runningIDs.remove(job)
            $0.clients[id]!.running -= 1; $0.running -= 1; $0.lanes[priority.rawValue] -= 1
            if $0.clients[id]!.retired && $0.clients[id]!.running == 0 {
                $0.clients[id] = nil; $0.order.removeAll { $0 == id }
            }
        }
        drain()
    }
}

package enum WorkSchedulingError: Error, LocalizedError, Sendable {
    case full
    package var errorDescription: String? { "Too much background work is waiting. Try again shortly" }
}
