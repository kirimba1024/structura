import PixelUI
import Editing
import WorldModel
import Voxel
import Meshing
import Diagnostics
import WorldFiles
import Concurrency
import AppKit
import SwiftUI

struct Issue: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let text: String
}

@MainActor final class IssueLog: ObservableObject, IssueSink {
    static let capacity = 32
    @Published private(set) var issues: [Issue] = []
    let journal: ActionJournal?
    let mode: DiagnosticMode
    private(set) var occurrenceCount = 0
    private var repetitions: [String: (count: Int,last: Double)] = [:]
    private(set) var heartbeat: MainThreadHeartbeat?
    var enabled: Bool { mode != .off }

    init(directory: URL?,mode: DiagnosticMode = .normal) {
        self.mode = mode
        journal = mode == .off ? nil : directory.map { ActionJournal(directory: $0) }
    }

    var details: String {
        issues.map { "\($0.date.formatted(date: .abbreviated,time: .standard))\n\($0.text)" }.joined(separator: "\n\n")
    }

    func report(_ text: String,code: String = "operation.issue",operation: String? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        issues.removeAll { $0.text == text }
        issues.append(Issue(date: Date(),text: text))
        if issues.count > Self.capacity { issues.removeFirst(issues.count-Self.capacity) }
        guard mode != .off else { return }
        occurrenceCount += 1
        let now = ProcessInfo.processInfo.systemUptime
        let previous = repetitions[text]
        if repetitions.count >= Self.capacity,previous == nil { repetitions = [:] }
        let count = (previous?.count ?? 0)+1
        let emit = previous == nil || now-(previous?.last ?? now) >= 30
        repetitions[text] = (count,emit ? now : previous!.last)
        guard emit else { return }
        DiagnosticLogging.issue(text,code: code)
        var fields = ["kind":"issue","code":code,"text":String(text.prefix(3000)),"occurrences":String(count)]
        fields["operation_id"] = operation
        record(fields)
    }

    func action(_ label: String,status: String,started: Double,details: @autoclosure () -> [String: String] = [:]) {
        guard mode != .off else { return }
        var fields = details()
        fields["kind"] = "action"; fields["label"] = label; fields["status"] = status
        fields["seconds"] = String(format: "%.3f",max(0,ProcessInfo.processInfo.systemUptime-started))
        record(fields)
    }

    func clear() { issues = []; repetitions = [:] }

    func beginActivity(command: String,screen: String,revision: UInt64?) -> UUID? {
        guard mode == .profile else { return nil }
        if heartbeat == nil {
            heartbeat = MainThreadHeartbeat(record: { [weak self] event in
                Task { @MainActor in self?.recordHeartbeat(event) }
            })
        }
        return heartbeat?.begin(MainThreadActivity(command: command,screen: screen,revision: revision))
    }

    func endActivity(_ id: UUID?) { heartbeat?.end(id) }

    func recordHeartbeat(_ event: MainThreadStall) {
        guard mode == .profile,event.milliseconds.isFinite,event.milliseconds >= 100 else { return }
        var fields = ["kind":"main_thread_stall","milliseconds":String(format: "%.3f",event.milliseconds),
            "command":event.activity.command,"screen":event.activity.screen]
        fields["revision"] = event.activity.revision.map(String.init)
        record(fields)
        if event.isIssue {
            report("Main thread stalled for \(Int(event.milliseconds)) ms during \(event.activity.command) (\(event.activity.screen))",code: "main_thread.stall")
        }
    }

    func loading(_ progress: LoadingProgress) {
        guard mode != .off,journal != nil else { return }
        let value = progress.snapshot
        record(["kind": "stages","name": value.name,"outcome": value.outcome?.rawValue ?? "In progress",
                "seconds": String(format: "%.3f",value.elapsed(at: ProcessInfo.processInfo.systemUptime)),
                "stages": value.stages.map { "\($0.title): "+String(format: "%.3f s",$0.seconds) }.joined(separator: "; ")])
    }

    func performance(_ data: Data) { journal?.writePerformance(data) }

    func copyDetails() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(details,forType: .string)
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
    var compact = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            if compact {
                HStack(spacing: 2) { Image(systemName: "exclamationmark.triangle"); if !log.issues.isEmpty { Text(log.issues.count > 99 ? "99+" : "\(log.issues.count)").font(Appearance.note) } }
            } else { Text("Issues \(log.issues.count)") }
        }.disabled(log.issues.isEmpty).frame(width: compact ? 48 : 104)
            .help("Issues · \(log.issues.count) · Read or copy recent problems").accessibilityLabel("Issues, \(log.issues.count)")
    }
}

struct IssuesSheet: View {
    @ObservedObject var log: IssueLog
    var editing: EditingSession? = nil
    var center: ColumnAddress = ColumnAddress(x: 0,z: 0)
    @State private var recordsShown = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("Issues").font(Appearance.title)
            HStack {
                Button("Recent issues") { recordsShown = false }.buttonStyle(PixelButtonStyle(selected: !recordsShown))
                Button("Quarantined records") { recordsShown = true }.buttonStyle(PixelButtonStyle(selected: recordsShown))
                    .disabled(editing == nil || editing?.structure != nil).help("Open a Java world to inspect its saved records")
            }
            if recordsShown,let editing {
                QuarantineRecordsPanel(editing: editing,center: center,preview: { dismiss() })
            } else {
            ScrollView {
                Text(log.issues.isEmpty ? "No issues recorded." : log.details)
                    .font(.system(size: 11,design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity,alignment: .leading).padding(8)
            }
            .frame(height: editing == nil ? 280 : 380).background(Color.white.opacity(0.6)).border(Appearance.muted,width: 1)
            }
            HStack {
                Button("Copy details") { log.copyDetails() }.disabled(log.issues.isEmpty)
                Spacer()
                Button("Clear reviewed issues") { log.clear(); dismiss() }.disabled(log.issues.isEmpty)
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: editing == nil ? 560 : 760).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}
