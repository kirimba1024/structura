import Foundation
import Synchronization

package enum WorkPriority: Int, CaseIterable, Sendable {
    case interactive, foreground, maintenance
    package var limit: Int {
        switch self {
        case .interactive: 2
        case .foreground: 6
        case .maintenance: 1
        }
    }
    package var quality: DispatchQoS {
        switch self {
        case .interactive: .userInitiated
        case .foreground: .userInitiated
        case .maintenance: .utility
        }
    }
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
    package typealias Profile = @Sendable (String, @Sendable () -> WorkOutcome) -> WorkOutcome
    private struct Scheduled: Sendable {
        let clientID: UUID
        let priority: WorkPriority
        let job: Job
        let categoryName: String
        let profile: Profile?
    }
    private struct Job: Sendable {
        let id: UUID
        let queuedAt: Double?
        let isProfiled: Bool
        let execute: @Sendable () -> WorkOutcome
    }
    private struct Client {
        let priority: WorkPriority
        let limit: Int
        let categoryIndex: Int
        var running = 0
        var retired = false
        var waiting: [Job] = []
        var runningJobIDs = Set<UUID>()
    }
    private struct State {
        var clients: [UUID: Client] = [:]
        var clientOrder: [UUID] = []
        var running = 0
        var waiting = 0
        var runningByPriority = [Int](repeating: 0, count: WorkPriority.allCases.count)
        var priorityCursor = 0
        var mode = DiagnosticMode.normal
        var metrics: [WorkMetrics] = []
        var categoryIndexByName: [String: Int] = [:]
        var cancellationRequestedAt: [UUID: Double] = [:]
        var profileUntil = 0.0
        var profileJobsRemaining = 0
        var profile: Profile?
    }
    package static let shared = WorkScheduler()
    package static let concurrency = 8
    package static let categoryLimit = 64
    private let state = Mutex(State())
    private let queuesByPriority = WorkPriority.allCases.map { DispatchQueue(label: "Structura work \($0)", qos: $0.quality, attributes: .concurrent) }
    private let priorityCycle: [WorkPriority] = [.interactive, .foreground, .interactive, .foreground, .maintenance]
    package var statistics: Statistics { state.withLock { lockedState in Statistics(running: lockedState.running, waiting: lockedState.waiting) } }

    package init(mode: DiagnosticMode = .normal) { configure(mode) }

    package func configure(_ mode: DiagnosticMode, profile: Profile? = nil) {
        state.withLock { lockedState in
            lockedState.mode = mode
            lockedState.profile = profile
            lockedState.profileUntil = mode == .profile ? ProcessInfo.processInfo.systemUptime + 60 : 0
            lockedState.profileJobsRemaining = mode == .profile ? 10_000 : 0
        }
    }

    package func report() -> WorkReport {
        state.withLock { lockedState in
            WorkReport(
                mode: lockedState.mode, running: lockedState.running, waiting: lockedState.waiting, categoryLimit: Self.categoryLimit,
                timingSampleDenominator: 64, bucketUpperBoundsMilliseconds: WorkDuration.bounds,
                profileJobsRemaining: lockedState.profileJobsRemaining,
                profileActive: lockedState.mode == .profile && lockedState.profileJobsRemaining > 0
                    && ProcessInfo.processInfo.systemUptime < lockedState.profileUntil, categories: lockedState.metrics)
        }
    }

    package func register(name: String, limit: Int, priority: WorkPriority) -> UUID {
        let id = UUID()
        state.withLock { lockedState in
            let name = String(name.prefix(128))
            let categoryName = lockedState.metrics.count >= Self.categoryLimit - 1 && lockedState.categoryIndexByName[name] == nil ? "Other work" : name
            let categoryIndex: Int
            if let existing = lockedState.categoryIndexByName[categoryName] {
                categoryIndex = existing
            } else {
                categoryIndex = lockedState.metrics.count
                lockedState.categoryIndexByName[categoryName] = categoryIndex
                lockedState.metrics.append(WorkMetrics(name: categoryName))
            }
            lockedState.clients[id] = Client(priority: priority, limit: limit, categoryIndex: categoryIndex)
            lockedState.clientOrder.append(id)
        }
        return id
    }

    package func retire(_ id: UUID) {
        state.withLock { lockedState in
            guard var client = lockedState.clients[id] else { return }
            client.retired = true
            if client.running == 0 && client.waiting.isEmpty {
                lockedState.clients[id] = nil
                lockedState.clientOrder.removeAll { $0 == id }
            } else {
                lockedState.clients[id] = client
            }
        }
    }

    package func outstanding(_ id: UUID) -> Int {
        state.withLock { lockedState in (lockedState.clients[id]?.running ?? 0) + (lockedState.clients[id]?.waiting.count ?? 0) }
    }

    package func enqueue(client: UUID, id: UUID, cancelled: @Sendable () -> Bool, execute: @escaping @Sendable () -> WorkOutcome) -> Bool {
        let accepted = state.withLock { lockedState in
            guard let registeredClient = lockedState.clients[client] else { return false }
            guard lockedState.waiting < 1024, !registeredClient.retired, !cancelled() else {
                if lockedState.mode != .off { lockedState.metrics[registeredClient.categoryIndex].rejected += 1 }
                return false
            }
            let profilesJob =
                lockedState.mode == .profile && lockedState.profileJobsRemaining > 0
                && ProcessInfo.processInfo.systemUptime < lockedState.profileUntil
            if profilesJob { lockedState.profileJobsRemaining -= 1 }
            let samplesTiming = lockedState.mode != .off && (profilesJob || id.uuid.0 & 63 == 0)
            let queuedAt = samplesTiming ? ProcessInfo.processInfo.systemUptime : nil
            lockedState.clients[client]!.waiting.append(Job(id: id, queuedAt: queuedAt, isProfiled: profilesJob, execute: execute))
            lockedState.waiting += 1
            if lockedState.mode != .off {
                lockedState.metrics[registeredClient.categoryIndex].accepted += 1
                lockedState.metrics[registeredClient.categoryIndex].waitingPeak = max(
                    lockedState.metrics[registeredClient.categoryIndex].waitingPeak, lockedState.clients[client]!.waiting.count)
            }
            return true
        }
        if accepted { drain() }
        return accepted
    }

    package func cancel(client: UUID, id: UUID) {
        state.withLock { lockedState in
            guard let index = lockedState.clients[client]?.waiting.firstIndex(where: { $0.id == id }) else {
                if lockedState.mode != .off, lockedState.clients[client]?.runningJobIDs.contains(id) == true, lockedState.cancellationRequestedAt[id] == nil {
                    lockedState.cancellationRequestedAt[id] = ProcessInfo.processInfo.systemUptime
                    lockedState.metrics[lockedState.clients[client]!.categoryIndex].cancellationRequests += 1
                }
                return
            }
            if lockedState.mode != .off {
                lockedState.metrics[lockedState.clients[client]!.categoryIndex].cancelled += 1
                lockedState.metrics[lockedState.clients[client]!.categoryIndex].cancelledWhileWaiting += 1
            }
            lockedState.clients[client]!.waiting.remove(at: index)
            lockedState.waiting -= 1
        }
        drain()
    }

    private func drain() {
        let readyJobs = state.withLock { lockedState -> [Scheduled] in
            var readyJobs: [Scheduled] = []
            while lockedState.running < Self.concurrency {
                var selectedClient: (UUID, WorkPriority)?
                for offset in 0..<priorityCycle.count {
                    let priority = priorityCycle[(lockedState.priorityCursor + offset) % priorityCycle.count]
                    guard lockedState.runningByPriority[priority.rawValue] < priority.limit else { continue }
                    if let id = lockedState.clientOrder.first(where: { id in
                        guard let client = lockedState.clients[id] else { return false }
                        return client.priority == priority && !client.retired && client.running < client.limit && !client.waiting.isEmpty
                    }) {
                        selectedClient = (id, priority)
                        lockedState.priorityCursor = (lockedState.priorityCursor + offset + 1) % priorityCycle.count
                        break
                    }
                }
                guard let (id, priority) = selectedClient else { break }
                let job = lockedState.clients[id]!.waiting.removeFirst()
                if lockedState.mode != .off { lockedState.clients[id]!.runningJobIDs.insert(job.id) }
                lockedState.clients[id]!.running += 1
                lockedState.running += 1
                lockedState.waiting -= 1
                lockedState.runningByPriority[priority.rawValue] += 1
                lockedState.clientOrder.removeAll { $0 == id }
                lockedState.clientOrder.append(id)
                let categoryIndex = lockedState.clients[id]!.categoryIndex
                if lockedState.mode != .off {
                    lockedState.metrics[categoryIndex].started += 1
                    if job.isProfiled { lockedState.metrics[categoryIndex].profileSamples += 1 }
                }
                readyJobs.append(
                    Scheduled(
                        clientID: id, priority: priority, job: job, categoryName: lockedState.metrics[categoryIndex].name,
                        profile: job.isProfiled ? lockedState.profile : nil))
            }
            return readyJobs
        }
        for scheduled in readyJobs {
            queuesByPriority[scheduled.priority.rawValue].async {
                let job = scheduled.job
                let started = job.queuedAt.map { _ in ProcessInfo.processInfo.systemUptime }
                let outcome = scheduled.profile.map { $0(scheduled.categoryName, job.execute) } ?? job.execute()
                let finished = started.map { _ in ProcessInfo.processInfo.systemUptime }
                self.finished(
                    scheduled.clientID, jobID: job.id, priority: scheduled.priority, outcome: outcome, queuedAt: job.queuedAt, started: started,
                    finished: finished)
            }
        }
    }

    private func finished(_ clientID: UUID, jobID: UUID, priority: WorkPriority, outcome: WorkOutcome, queuedAt: Double?, started: Double?, finished: Double?) {
        var failure: WorkFailureReason?
        if case .failed(let error) = outcome, state.withLock({ $0.mode != .off }) {
            failure = WorkFailureReason(error)
        }
        state.withLock { lockedState in
            if lockedState.mode != .off {
                let categoryIndex = lockedState.clients[clientID]!.categoryIndex
                if let cancelRequestedAt = lockedState.cancellationRequestedAt.removeValue(forKey: jobID) {
                    lockedState.metrics[categoryIndex].cancellationRelease.record((ProcessInfo.processInfo.systemUptime - cancelRequestedAt) * 1000)
                }
                switch outcome {
                case .completed: lockedState.metrics[categoryIndex].completed += 1
                case .failed: lockedState.metrics[categoryIndex].recordFailure(failure)
                case .cancelled: lockedState.metrics[categoryIndex].cancelled += 1
                }
                if let queuedAt, let started, let finished {
                    lockedState.metrics[categoryIndex].queue.record((started - queuedAt) * 1000)
                    lockedState.metrics[categoryIndex].execution.record((finished - started) * 1000)
                }
            }
            lockedState.clients[clientID]!.runningJobIDs.remove(jobID)
            lockedState.clients[clientID]!.running -= 1
            lockedState.running -= 1
            lockedState.runningByPriority[priority.rawValue] -= 1
            if lockedState.clients[clientID]!.retired && lockedState.clients[clientID]!.running == 0 {
                lockedState.clients[clientID] = nil
                lockedState.clientOrder.removeAll { $0 == clientID }
            }
        }
        drain()
    }
}

package enum WorkSchedulingError: Error, LocalizedError, Sendable {
    case full
    package var errorDescription: String? { "Too much background work is waiting. Try again shortly" }
}
