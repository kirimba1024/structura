import AppKit
import SwiftUI

struct Issue: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let text: String
}

actor ActionJournal {
    static let limit = 4 << 20
    nonisolated let file: URL

    init(directory: URL) { file = directory.appendingPathComponent("actions.jsonl") }

    func write(_ fields: [String: String]) {
        let manager = FileManager.default
        guard var line = try? JSONSerialization.data(withJSONObject: fields,options: [.sortedKeys]) else { return }
        line.append(10)
        do {
            try manager.createDirectory(at: file.deletingLastPathComponent(),withIntermediateDirectories: true)
            if let size = try? manager.attributesOfItem(atPath: file.path)[.size] as? Int,size+line.count > Self.limit {
                let previous = file.deletingLastPathComponent().appendingPathComponent("actions.1.jsonl")
                try? manager.removeItem(at: previous)
                try manager.moveItem(at: file,to: previous)
            }
            if let handle = try? FileHandle(forWritingTo: file) {
                defer { try? handle.close() }
                try handle.seekToEnd(); try handle.write(contentsOf: line)
            } else { try line.write(to: file,options: .atomic) }
        } catch {}
    }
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
        if !log.issues.isEmpty {
            Button("Issues (\(log.issues.count))…",action: open).help("Read or copy the full details of recent problems")
        }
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
