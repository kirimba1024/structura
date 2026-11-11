import AppKit
import Concurrency
import Diagnostics
import Meshing

@MainActor final class PerformanceDiagnostics {
    private let work = LatestTask()
    private let pool = WorkPool(name: "Session diagnostics", count: 1, priority: .maintenance)
    private let issues: IssueLog
    private var lastSample = -Double.infinity

    init(issues: IssueLog) { self.issues = issues }

    func collect(workspace: DocumentWorkspace?, source: String?, camera: SIMD3<Double>, opening: LoadingProgress.Snapshot?, saving: LoadingProgress.Snapshot?)
        async throws -> Data
    {
        async let rendering = workspace?.renderer.report()
        async let terrain = workspace?.coordinator.statistics()
        async let document = workspace?.document.presentation()
        async let maps = workspace?.mapDiagnostics()
        var report = await SessionReport(
            source: source, camera: camera, renderer: rendering, terrain: terrain, document: document, opening: opening, saving: saving)
        report.maps = try await maps
        report.execution = WorkScheduler.shared.report()
        report.journal = issues.journal?.statistics
        report.issueOccurrences = issues.occurrenceCount
        try Task.checkCancellation()
        let heartbeat = issues.heartbeat
        return try await pool.run { [report, heartbeat] in
            var report = report
            report.memory = ProcessMemory.read()
            report.mainThread = heartbeat?.statistics
            return try report.encode()
        }
    }

    func record(at time: Double, snapshot: @escaping @MainActor () async throws -> Data) {
        guard issues.journal != nil, time - lastSample >= 30, !work.running else { return }
        lastSample = time
        work.start { [self] ticket in
            do {
                let report = try await snapshot()
                if work.accepts(ticket) { issues.performance(report) }
            } catch is CancellationError {
            } catch {
                if work.accepts(ticket) { issues.report("Performance report failed: \(error.localizedDescription)", code: "diagnostics.snapshot_failed") }
            }
        }
    }

    func copy(snapshot: @escaping @MainActor () async throws -> Data) {
        work.start { [self] ticket in
            do {
                let report = try await snapshot()
                guard work.accepts(ticket) else { return }
                issues.performance(report)
                guard work.accepts(ticket), let text = String(data: report, encoding: .utf8) else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } catch is CancellationError {
            } catch {
                if work.accepts(ticket) { issues.report("Performance report failed: \(error.localizedDescription)") }
            }
        }
    }

    func cancel() {
        work.cancel()
        lastSample = -Double.infinity
    }
}
