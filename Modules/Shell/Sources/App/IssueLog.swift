import AppKit
import Concurrency
import Diagnostics
import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldFiles
import WorldModel

struct Issue: Identifiable, Sendable {
    enum Key: Hashable, Sendable {
        case message(String)
        case group(code: String, operation: String?, name: String)
    }
    let id = UUID()
    let key: Key
    var date: Date
    var text: String
    var occurrences = 1
    var examples: [String]

    var details: String {
        guard occurrences > 1 else { return text }
        return "Occurrences: \(occurrences.formatted())\n" + examples.joined(separator: "\n")
    }
}

@MainActor final class IssueLog: ObservableObject, IssueSink {
    static let capacity = 32
    @Published private(set) var issues: [Issue] = []
    let journal: ActionJournal?
    let mode: DiagnosticMode
    private(set) var occurrenceCount = 0
    private var repetitions: [Issue.Key: (count: Int, last: Double)] = [:]
    private(set) var heartbeat: MainThreadHeartbeat?
    private var workspaceActivity: UUID?
    var enabled: Bool { mode != .off }

    init(directory: URL?, mode: DiagnosticMode = .normal) {
        self.mode = mode
        journal = mode == .off ? nil : directory.map { ActionJournal(directory: $0) }
    }

    var details: String {
        issues.map { "\($0.date.formatted(date: .abbreviated,time: .standard))\n\($0.details)" }.joined(separator: "\n\n")
    }

    func report(_ text: String, code: String = "operation.issue", operation: String? = nil) {
        append(text, code: code, operation: operation, group: nil)
    }

    func report(_ text: String, code: String, operation: String?, group: String) {
        append(text, code: code, operation: operation, group: group)
    }

    private func append(_ text: String, code: String, operation: String?, group: String?) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let key = group.map { Issue.Key.group(code: code, operation: operation, name: $0) } ?? .message(text)
        var issue: Issue
        if let index = issues.firstIndex(where: { $0.key == key }) {
            issue = issues.remove(at: index)
            issue.date = Date()
            issue.text = text
            issue.occurrences += 1
            if !issue.examples.contains(text) {
                if issue.examples.count == 3 { issue.examples[2] = text } else { issue.examples.append(text) }
            }
        } else {
            issue = Issue(key: key, date: Date(), text: text, examples: [text])
        }
        issues.append(issue)
        if issues.count > Self.capacity { issues.removeFirst(issues.count - Self.capacity) }
        guard mode != .off else { return }
        occurrenceCount += 1
        let now = ProcessInfo.processInfo.systemUptime
        let journalKey = Issue.Key.group(code: code, operation: operation, name: text)
        let previous = repetitions[journalKey]
        if repetitions.count >= Self.capacity, previous == nil { repetitions = [:] }
        let count = (previous?.count ?? 0) + 1
        let emit = previous == nil || now - (previous?.last ?? now) >= 30
        repetitions[journalKey] = (count, emit ? now : previous!.last)
        guard emit else { return }
        DiagnosticLogging.issue(text, code: code)
        var fields = ["kind": "issue", "code": code, "text": String(text.prefix(3000)), "occurrences": String(count)]
        fields["operation_id"] = operation
        fields["group"] = group.map { String($0.prefix(3000)) }
        record(fields)
    }

    func action(_ label: String, status: String, started: Double, details: @autoclosure () -> [String: String] = [:]) {
        guard mode != .off else { return }
        var fields = details()
        fields["kind"] = "action"
        fields["label"] = label
        fields["status"] = status
        fields["seconds"] = String(format: "%.3f", max(0, ProcessInfo.processInfo.systemUptime - started))
        record(fields)
    }

    func clear() {
        issues = []
        repetitions = [:]
    }

    func beginActivity(command: String, screen: String, revision: UInt64?) -> UUID? {
        guard mode == .profile else { return nil }
        prepareHeartbeat()
        return heartbeat?.begin(MainThreadActivity(command: command, screen: screen, revision: revision))
    }

    private func prepareHeartbeat() {
        if heartbeat == nil {
            heartbeat = MainThreadHeartbeat(record: { [weak self] event in
                Task { @MainActor in self?.recordHeartbeat(event) }
            })
        }
    }

    func observeWorkspace(screen: String, revision: UInt64?) {
        guard mode != .off, journal != nil else { return }
        prepareHeartbeat()
        let activity = MainThreadActivity(command: "Viewport", screen: screen, revision: revision)
        if let workspaceActivity { heartbeat?.update(workspaceActivity, activity: activity) } else { workspaceActivity = heartbeat?.begin(activity) }
    }

    func stopObservingWorkspace() {
        heartbeat?.end(workspaceActivity)
        workspaceActivity = nil
    }

    func endActivity(_ id: UUID?) { heartbeat?.end(id) }

    func recordHeartbeat(_ event: MainThreadStall) {
        guard mode != .off, event.milliseconds.isFinite, event.milliseconds >= 100 else { return }
        var fields = [
            "kind": "main_thread_stall", "milliseconds": String(format: "%.3f", event.milliseconds),
            "command": event.activity.command, "screen": event.activity.screen,
        ]
        fields["revision"] = event.activity.revision.map(String.init)
        record(fields)
        if event.isIssue, mode == .profile {
            report(
                "Main thread stalled for \(Int(event.milliseconds)) ms during \(event.activity.command) (\(event.activity.screen))", code: "main_thread.stall")
        }
    }

    func loading(_ progress: LoadingProgress) {
        guard mode != .off, journal != nil else { return }
        let value = progress.snapshot
        record([
            "kind": "stages", "name": value.name, "outcome": value.outcome?.rawValue ?? "In progress",
            "seconds": String(format: "%.3f", value.elapsed(at: ProcessInfo.processInfo.systemUptime)),
            "stages": value.stages.map { "\($0.title): " + String(format: "%.3f s", $0.seconds) }.joined(separator: "; "),
        ])
    }

    func performance(_ data: Data) { journal?.writePerformance(data) }

    func copyDetails() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(details, forType: .string)
    }

    private func record(_ fields: [String: String]) {
        guard let journal else { return }
        var fields = fields
        fields["time"] = Date().ISO8601Format()
        journal.write(fields)
    }
}

struct IssuesButton: View {
    @ObservedObject var log: IssueLog
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 3) {
                ActionIcon("exclamationmark.triangle.fill", size: 24)
                if !log.issues.isEmpty {
                    Text(log.issues.count > 99 ? "99+" : "\(log.issues.count)").font(.system(size: 12, weight: .bold, design: .monospaced))
                }
            }.foregroundStyle(log.issues.isEmpty ? Appearance.ink : Color(red: 1, green: 0.24, blue: 0.18))
                .shadow(color: Appearance.paper, radius: 1)
                .frame(width: 48, height: Appearance.controlHeight).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .hoverHint("Issues · \(log.issues.count)\nRead or copy recent problems, including their affected files and locations.").accessibilityLabel(
                "Issues, \(log.issues.count)")
    }
}

struct IssuesSheet: View {
    @ObservedObject var log: IssueLog
    var editing: EditingSession? = nil
    var center: ColumnAddress = ColumnAddress(x: 0, z: 0)
    @State private var recordsShown = false
    @State private var recordCount = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Issues").font(Appearance.title)
            if recordCount > 0 {
                PixelActionGroup {
                    IconActionButton(
                        "list.bullet", title: "Recent issues", detail: "Show recent errors and recovery details for this session.", selected: !recordsShown
                    ) { recordsShown = false }
                    IconActionButton(
                        "exclamationmark.triangle", title: "Unreadable records · \(recordCount)",
                        detail: "Review preserved raw records that could not be decoded. Reading them does not change world files.", selected: recordsShown
                    ) { recordsShown = true }
                    .hoverHint(
                        "Unreadable saved records\nThese records are kept unchanged because their contents could not be interpreted safely. Inspect them only when you need to diagnose that area; normal editing can continue."
                    )
                }
            }
            if recordsShown, let editing {
                QuarantineRecordsPanel(editing: editing, center: center, preview: { dismiss() })
            } else {
                ScrollView {
                    Text(log.issues.isEmpty ? "No issues recorded." : log.details)
                        .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .frame(height: 220).background(Color.white.opacity(0.6)).border(Appearance.muted, width: 1)
            }
            PixelActionGroup {
                IconActionButton(
                    "doc.on.doc", title: "Copy details",
                    detail: "Copy the visible issue details for inspection or sharing. The issue list and document stay unchanged."
                ) { log.copyDetails() }.disabled(log.issues.isEmpty)
                IconActionButton(
                    "trash", title: "Clear list", detail: "Clear this session's issue list and close it. World contents and quarantined records stay unchanged."
                ) {
                    log.clear()
                    dismiss()
                }.disabled(log.issues.isEmpty)
                IconActionButton("xmark", title: "Close", detail: "Close Issues and return to the editor. The recorded issues remain available.") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: recordsShown ? 760 : 560).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
        .task {
            guard let editing, editing.structure == nil else { return }
            do {
                let query = try await editing.document.quarantined(around: center)
                guard !Task.isCancelled else { return }
                recordCount = query.total
                if !query.errors.isEmpty {
                    log.report("Some nearby saved records could not be checked: " + query.errors.joined(separator: "; "), code: "world.record_review")
                }
            } catch is CancellationError {} catch { log.report(error.localizedDescription, code: "world.record_review") }
        }
    }
}
