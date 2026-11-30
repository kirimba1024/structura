import AppKit
import Concurrency
import Diagnostics
import Editing
import Meshing
import Observation
import PixelUI
import SwiftUI
import Voxel
import WorldFiles
import WorldModel

struct Issue: Identifiable, Sendable {
    enum Severity: String, Hashable, Sendable {
        case warning, error
    }
    struct Key: Hashable, Sendable {
        enum Target: Hashable, Sendable {
            case message(String)
            case group(code: String, operation: String?, name: String)
        }
        let severity: Severity
        let target: Target
    }
    let id = UUID()
    let key: Key
    var date: Date
    var text: String
    var occurrences = 1
    var examples: [String]
    var severity: Severity { key.severity }

    var details: String {
        guard occurrences > 1 else { return text }
        return "Occurrences: \(occurrences.formatted())\n" + examples.joined(separator: "\n")
    }

    var logEntry: String {
        let timestamp = date.formatted(date: .abbreviated, time: .standard)
        return "\(timestamp) · \(severity.rawValue.capitalized)\n\(details)"
    }
}

@MainActor final class IssueLog: ObservableObject, IssueSink {
    static let capacity = 32
    @Published private(set) var issues: [Issue] = []
    let journal: ActionJournal?
    let mode: DiagnosticMode
    private(set) var occurrenceCount = 0
    private var repetitions: [Issue.Key: (count: Int, last: Double)] = [:]
    private var resourceWarnings = Set<String>()
    private(set) var heartbeat: MainThreadHeartbeat?
    private var workspaceActivity: UUID?
    var enabled: Bool { mode != .off }

    init(directory: URL?, mode: DiagnosticMode = .normal) {
        self.mode = mode
        journal = mode == .off ? nil : directory.map { ActionJournal(directory: $0) }
    }

    var details: String {
        issues.map(\.logEntry).joined(separator: "\n\n")
    }

    var errorCount: Int { issues.count { $0.severity == .error } }
    var warningCount: Int { issues.count - errorCount }
    var countDescription: String {
        let errors = errorCount
        let warnings = issues.count - errors
        return "\(errors) \(errors == 1 ? "error" : "errors"), \(warnings) \(warnings == 1 ? "warning" : "warnings")"
    }

    func report(_ text: String, code: String = "operation.issue", operation: String? = nil) {
        append(text, code: code, operation: operation, group: nil)
    }

    func report(_ text: String, code: String, operation: String?, group: String) {
        append(text, code: code, operation: operation, group: group)
    }

    func reportWarning(_ text: String, code: String) {
        append(text, code: code, operation: nil, group: nil, severity: .warning)
    }

    func reportResourceWarnings(_ messages: [String]) {
        let previous = resourceWarnings
        let visible = Set(issues.lazy.filter { $0.severity == .warning }.map(\.text))
        resourceWarnings.removeAll(keepingCapacity: true)
        for message in messages.prefix(128) where resourceWarnings.insert(message).inserted {
            if !previous.contains(message), !visible.contains(message) { reportWarning(message, code: "resources.fallback") }
        }
    }

    private func append(_ text: String, code: String, operation: String?, group: String?, severity: Issue.Severity = .error) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let target: Issue.Key.Target = group.map { .group(code: code, operation: operation, name: $0) } ?? .message(text)
        let key = Issue.Key(severity: severity, target: target)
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
        let journalKey = Issue.Key(severity: severity, target: .group(code: code, operation: operation, name: text))
        let previous = repetitions[journalKey]
        if repetitions.count >= Self.capacity, previous == nil { repetitions = [:] }
        let count = (previous?.count ?? 0) + 1
        let emit = previous == nil || now - (previous?.last ?? now) >= 30
        repetitions[journalKey] = (count, emit ? now : previous!.last)
        guard emit else { return }
        DiagnosticLogging.issue(text, code: code, warning: severity == .warning)
        var fields = ["kind": "issue", "severity": severity.rawValue, "code": code, "text": String(text.prefix(3000)), "occurrences": String(count)]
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
        resourceWarnings.removeAll()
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
        Self.copy(details)
    }

    static func copy(_ text: String, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    @discardableResult func copyPrepared(
        to pasteboard: NSPasteboard = .general, prepare: @escaping @MainActor () async throws -> String,
        finished: @escaping @MainActor () -> Void = {}
    ) -> Task<Void, Never> {
        let originalChangeCount = pasteboard.changeCount
        return Task {
            defer { finished() }
            do {
                let text = try await prepare()
                guard !Task.isCancelled, pasteboard.changeCount == originalChangeCount else { return }
                Self.copy(text, to: pasteboard)
            } catch is CancellationError {} catch {
                if !Task.isCancelled { report(error.localizedDescription, code: "clipboard.copy") }
            }
        }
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
        let errors = log.errorCount
        let count = errors > 0 ? errors : log.warningCount
        let symbol = count > 0 ? CommandIcon.issues.symbol : CommandIcon.issuesLog.symbol
        let tint = errors > 0 ? Color(red: 1, green: 0.24, blue: 0.18) : count > 0 ? Color(nsColor: .systemOrange) : Appearance.ink
        Button(action: open) {
            HStack(spacing: 3) {
                ActionIcon(symbol, size: Appearance.iconSize)
                if count > 0 {
                    Text(count, format: .number).font(.system(size: 12, weight: .bold, design: .monospaced))
                }
            }.foregroundStyle(tint)
                .frame(width: 48)
        }.buttonStyle(PixelButtonStyle(horizontalPadding: 0, bordered: false))
            .hoverHint("Issues · \(log.countDescription)\nRead or copy recent errors and warnings.")
            .accessibilityLabel("Issues, \(log.countDescription)")
    }
}

struct IssuesSheet: View {
    @Observable @MainActor final class RecordsTab {
        let editing: EditingSession
        let center: ColumnAddress
        let review: QuarantineReview
        var shown = false

        init(editing: EditingSession, center: ColumnAddress) {
            self.editing = editing
            self.center = center
            review = QuarantineReview(worker: editing.files)
        }
    }

    @ObservedObject var log: IssueLog
    @State private var records: RecordsTab?
    @State private var pageIndex = 0
    @Environment(\.dismiss) private var dismiss

    init(log: IssueLog, editing: EditingSession? = nil, center: ColumnAddress = .init(x: 0, z: 0)) {
        self.init(log: log, records: editing.flatMap { $0.structure == nil ? RecordsTab(editing: $0, center: center) : nil })
    }

    init(log: IssueLog, records: RecordsTab?) {
        self.log = log
        _records = State(initialValue: records)
    }

    var body: some View {
        let request = records?.review.pageRequest
        let recordsShown = records?.shown == true
        let page = ListPage(index: pageIndex, total: log.issues.count, size: 5)
        VStack(alignment: .leading, spacing: 12) {
            Text("Issues").font(Appearance.title)
            if let records, recordsShown || records.review.offersRecords {
                @Bindable var tab = records
                let recordsTitle = records.review.recordCountDescription.map { "Unreadable records · \($0)" } ?? "Unreadable records"
                PixelActionGroup {
                    PixelChoiceToggle(
                        selection: $tab.shown, values: (false, true), symbol: { $0 ? "exclamationmark.triangle" : "list.bullet" },
                        title: { $0 ? recordsTitle : "Recent issues" },
                        detail: {
                            $0
                                ? "Review preserved raw records that could not be decoded. Reading them does not change world files."
                                : "Show recent errors and warnings for this session."
                        })
                }
            }
            if recordsShown, let records {
                QuarantineRecordsPanel(editing: records.editing, center: records.center, review: records.review, log: log, preview: { dismiss() })
            } else {
                ScrollView {
                    Text(log.issues.isEmpty ? "No issues recorded." : log.issues[page.rows].map(\.logEntry).joined(separator: "\n\n"))
                        .font(Appearance.note.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .frame(height: 220).background(Appearance.input).border(Appearance.muted, width: 1)
                .id(page.index)
                ListPageControls(page, subject: "issues") { pageIndex = $0 }
            }
            PixelActionGroup {
                if !recordsShown {
                    IconActionButton(
                        "doc.on.doc", title: "Copy log",
                        detail: "Copy this session's recent issue log. The issue list and document stay unchanged."
                    ) { log.copyDetails() }.disabled(log.issues.isEmpty)
                    IconActionButton(
                        "trash", title: "Clear log",
                        detail: "Clear this session's issue log and close it. World contents and quarantined records stay unchanged."
                    ) {
                        log.clear()
                        dismiss()
                    }.disabled(log.issues.isEmpty)
                }
                IconActionButton(
                    CommandIcon.cancel.symbol, title: "Close", detail: "Close Issues and return to the editor. The recorded issues remain available."
                ) { dismiss() }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: recordsShown ? 760 : 560).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
        .onChange(of: page.index) { _, value in pageIndex = value }
        .task(id: request) {
            guard let records, let request,
                let query = await records.review.load(document: records.editing.document, center: records.center, request: request),
                request.offset == 0, !query.errors.isEmpty
            else { return }
            log.report("Some nearby saved records could not be checked: " + query.errors.joined(separator: "; "), code: "world.record_review")
        }
    }
}
