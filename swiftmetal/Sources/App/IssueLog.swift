import AppKit
import SwiftUI

struct Issue: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let text: String
}

@MainActor final class IssueLog: ObservableObject {
    static let capacity = 32
    @Published private(set) var issues: [Issue] = []
    let journal: ActionJournal?

    init(directory: URL?) { journal = directory.map { ActionJournal(directory: $0) } }

    var details: String {
        issues.map { "\($0.date.formatted(date: .abbreviated,time: .standard))\n\($0.text)" }.joined(separator: "\n\n")
    }

    func report(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        issues.removeAll { $0.text == text }
        issues.append(Issue(date: Date(),text: text))
        if issues.count > Self.capacity { issues.removeFirst(issues.count-Self.capacity) }
        record(["kind": "issue","text": String(text.prefix(16000))])
    }

    func action(_ label: String,status: String,started: Date,details: [String: String] = [:]) {
        var fields = details
        fields["kind"] = "action"; fields["label"] = label; fields["status"] = status
        fields["seconds"] = String(format: "%.3f",Date().timeIntervalSince(started))
        record(fields)
    }

    func clear() { issues = [] }

    func loading(_ progress: LoadingProgress) {
        let value = progress.snapshot
        record(["kind": "stages","name": value.name,"outcome": value.outcome?.rawValue ?? "In progress",
                "seconds": String(format: "%.3f",value.elapsed(at: ProcessInfo.processInfo.systemUptime)),
                "stages": value.stages.map { "\($0.title): "+String(format: "%.3f s",$0.seconds) }.joined(separator: "; ")])
    }

    func performance(_ data: Data) async { await journal?.writePerformance(data) }

    func copyDetails() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(details,forType: .string)
    }

    private func record(_ fields: [String: String]) {
        guard let journal else { return }
        var fields = fields
        fields["time"] = Date().ISO8601Format()
        Task { await journal.write(fields) }
    }
}

struct IssuesButton: View {
    @ObservedObject var log: IssueLog
    let open: () -> Void

    var body: some View {
        Button("Issues \(log.issues.count)",action: open).disabled(log.issues.isEmpty)
            .frame(width: 104).help("Read or copy the full details of recent problems")
    }
}

struct IssuesSheet: View {
    @ObservedObject var log: IssueLog
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("Issues").font(Appearance.title)
            ScrollView {
                Text(log.issues.isEmpty ? "No issues recorded." : log.details)
                    .font(.system(size: 11,design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity,alignment: .leading).padding(8)
            }
            .frame(height: 280).background(Color.white.opacity(0.6)).border(Appearance.muted,width: 1)
            HStack {
                Button("Copy details") { log.copyDetails() }.disabled(log.issues.isEmpty)
                Spacer()
                Button("Clear reviewed issues") { log.clear(); dismiss() }.disabled(log.issues.isEmpty)
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 560).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}
