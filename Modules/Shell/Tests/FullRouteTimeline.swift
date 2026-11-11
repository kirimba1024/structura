import Editing
import Foundation
import Rendering
import WorldModel

@testable import Shell

struct FullRouteReceipt: Codable, Sendable {
    let action: FullRouteAction
    let plannedAt: Double
    let returnedAt: Double
    let revision: UInt64
    var feedbackFrame: Int?
    var feedbackCompletedAt: Double?
    var readyObservedAfter: Double
    var readyObservedAt: Double?
    var settledFrame: Int?
    var settledCompletedAt: Double?
}

struct FullRouteTimelineResult: Codable, Sendable {
    let startedAt: Double
    let windowEndedAt: Double
    let drainedAt: Double
    let requestedDeadlines: Int
    let slotLimitedDeadlines: Int
    let schedulingMissedDeadlines: Int
    let maximumPendingFrames: Int
    let readinessProbeIntervalMilliseconds: Double
    let readinessProbeMilliseconds: Double
    let receipts: [FullRouteReceipt]
}

@MainActor enum FullRouteTimeline {
    static func run(graphics: FullRouteMeasurementDriver, actions: FullRouteActionDriver, duration: Double) async throws -> FullRouteTimelineResult {
        let progress = FullRouteTimelineProgress()
        let started = ProcessInfo.processInfo.systemUptime
        let ended = started + duration
        var frameTasks: [Int: Task<FullRouteFrameRecord, Error>] = [:]
        var actionTask: Task<Void, Error>?
        var nextAction = 0
        var phase = FullRouteAction.flight
        var nextFrame = started
        var frameID = 0
        var deadlines = 0
        var limited = 0
        var schedulingMissed = 0
        var maximumPending = 0
        var lastLoop = started
        var lastProbe = started
        let probeInterval = 0.02
        var probeMilliseconds = 0.0
        var receipts: [FullRouteReceipt] = []
        var waitingReceipt: Int?
        do {
            while true {
                try Task.checkCancellation()
                let now = ProcessInfo.processInfo.systemUptime
                guard now < ended + 180 else { throw WorldError.invalid("The route exceeded its completion deadline") }
                let completed = progress.completedFrames
                progress.completedFrames.removeAll(keepingCapacity: true)
                for id in completed {
                    guard let task = frameTasks.removeValue(forKey: id) else { continue }
                    let frame = try await task.value
                    for index in receipts.indices
                    where frame.requestedAt >= receipts[index].returnedAt && frame.requestedDocumentRevision >= receipts[index].revision {
                        if receipts[index].feedbackCompletedAt == nil || frame.completedAt < receipts[index].feedbackCompletedAt! {
                            receipts[index].feedbackFrame = frame.index
                            receipts[index].feedbackCompletedAt = frame.completedAt
                        }
                        if let ready = receipts[index].readyObservedAt, frame.requestedAt >= ready, frame.view == "scene",
                            receipts[index].settledCompletedAt == nil || frame.completedAt < receipts[index].settledCompletedAt!
                        {
                            receipts[index].settledFrame = frame.index
                            receipts[index].settledCompletedAt = frame.completedAt
                            if waitingReceipt == index { waitingReceipt = nil }
                        }
                    }
                }
                if progress.actionFinished, let task = actionTask {
                    try await task.value
                    actionTask = nil
                    progress.actionFinished = false
                    guard let action = actions.records.last else { throw WorldError.invalid("The route action returned no receipt") }
                    let changed = action.revision != action.beforeRevision
                    receipts.append(
                        FullRouteReceipt(
                            action: action.action, plannedAt: started + duration * action.action.fraction,
                            returnedAt: action.returnedAt, revision: action.revision, readyObservedAfter: action.returnedAt,
                            readyObservedAt: changed ? nil : action.returnedAt))
                    waitingReceipt = receipts.count - 1
                }
                if let index = waitingReceipt, receipts[index].readyObservedAt == nil, now - lastProbe >= probeInterval {
                    let before = ProcessInfo.processInfo.systemUptime
                    let ready = try await graphics.exactReady(revision: receipts[index].revision)
                    let sampled = ProcessInfo.processInfo.systemUptime
                    probeMilliseconds += (sampled - before) * 1000
                    lastProbe = sampled
                    if ready { receipts[index].readyObservedAt = sampled } else { receipts[index].readyObservedAfter = sampled }
                }
                if actionTask == nil, waitingReceipt == nil, nextAction < FullRouteAction.allCases.count {
                    let next = FullRouteAction.allCases[nextAction]
                    if now >= started + duration * next.fraction {
                        phase = next
                        nextAction += 1
                        progress.actionFinished = false
                        actionTask = Task {
                            defer { progress.actionFinished = true }
                            try await actions.perform(next)
                        }
                    }
                }
                let stillWorking = actionTask != nil || waitingReceipt != nil || nextAction < FullRouteAction.allCases.count
                if now >= ended, !stillWorking, frameTasks.isEmpty { break }
                if now < ended || stillWorking {
                    let missed = max(0, Int((now - nextFrame) * 60))
                    schedulingMissed += missed
                    deadlines += missed
                    nextFrame += Double(missed) / 60
                    if phase == .flight { actions.advanceFlight(delta: max(0, now - lastLoop), time: now) }
                    deadlines += 1
                    if frameTasks.count < RenderingResources.frameSlots {
                        let id = frameID
                        frameID += 1
                        let label = phase.rawValue
                        frameTasks[id] = Task {
                            defer { progress.completedFrames.insert(id) }
                            return try await graphics.draw(action: label)
                        }
                        maximumPending = max(maximumPending, frameTasks.count)
                    } else {
                        limited += 1
                    }
                }
                lastLoop = now
                nextFrame += 1.0 / 60
                let pause = nextFrame - ProcessInfo.processInfo.systemUptime
                if pause > 0 { try await Task.sleep(for: .seconds(pause)) } else { await Task.yield() }
            }
        } catch {
            actionTask?.cancel()
            for task in frameTasks.values { task.cancel() }
            graphics.editing.cancel()
            await graphics.close()
            _ = try? await actionTask?.value
            for task in frameTasks.values { _ = try? await task.value }
            throw error
        }
        return FullRouteTimelineResult(
            startedAt: started, windowEndedAt: ended, drainedAt: ProcessInfo.processInfo.systemUptime,
            requestedDeadlines: deadlines, slotLimitedDeadlines: limited, schedulingMissedDeadlines: schedulingMissed, maximumPendingFrames: maximumPending,
            readinessProbeIntervalMilliseconds: probeInterval * 1000, readinessProbeMilliseconds: probeMilliseconds, receipts: receipts)
    }
}

@MainActor private final class FullRouteTimelineProgress {
    var completedFrames: Set<Int> = []
    var actionFinished = false
}
