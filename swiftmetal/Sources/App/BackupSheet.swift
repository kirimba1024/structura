import SwiftUI

struct BackupSheet: View {
    let session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @State private var backups: [WorldBackup]?
    @State private var chosen: WorldBackup.ID?
    @State private var reviews: [WorldBackup.ID: BackupReview] = [:]
    @State private var message = "Every save first copies the files it replaces. Restoring also copies the current files first, so it can be undone the same way."
    @State private var working = false
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("Backups").font(Appearance.title)
            if let backups {
                if backups.isEmpty { Text("This document has no backups yet.") }
                ScrollView {
                    LazyVStack(alignment: .leading,spacing: 0) {
                        ForEach(backups) { backup in row(backup) }
                    }
                }.frame(height: 200)
            } else {
                ProgressView().controlSize(.small)
            }
            PanelNote(message)
            HStack {
                Button("Verify") { verify() }.disabled(selected == nil || working)
                Button("Restore…") { confirming = true }.disabled(selected.flatMap { reviews[$0.id] }?.restorable != true || working)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20).frame(width: 520).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
        .task { backups = await session.listBackups() }
        .alert("Restore this backup?",isPresented: $confirming) {
            Button("Restore",role: .destructive) { restore() }
            Button("Cancel",role: .cancel) {}
        } message: {
            Text(confirmation)
        }
    }

    private var selected: WorldBackup? { backups?.first { $0.id == chosen } }

    private var confirmation: String {
        guard let backup = selected else { return "" }
        let changed = reviews[backup.id]?.changed.count ?? 0
        return "\(backup.files.count) files return to their state before the save of \(backup.date.formatted(date: .abbreviated,time: .shortened))."
            + (changed > 0 ? " \(changed) of them changed since then; those versions are backed up first." : "")
            + " Unsaved edits are offered for saving; the document reopens afterwards."
    }

    private func row(_ backup: WorldBackup) -> some View {
        Button { chosen = backup.id; message = describe(backup) } label: {
            HStack(spacing: 8) {
                Text(backup.date.formatted(date: .abbreviated,time: .standard))
                Text(backup.legacy ? "Python editor" : "Structura").font(Appearance.note)
                Spacer(minLength: 4)
                Text("\(backup.files.count) \(backup.files.count == 1 ? "file" : "files")").font(Appearance.note)
                if let review = reviews[backup.id] { Text(review.restorable ? "Verified" : "Damaged").font(Appearance.note) }
            }
            .padding(.vertical,3).padding(.horizontal,4)
            .background(chosen == backup.id ? Appearance.highlight : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(backup.files.map(\.path).joined(separator: "\n"))
    }

    private func describe(_ backup: WorldBackup) -> String {
        guard let review = reviews[backup.id] else { return "Verify checks the backup copies and compares them with the current files." }
        if !review.restorable { return "Damaged copies: \(review.damaged.joined(separator: ", ")). This backup cannot be restored." }
        if review.changed.isEmpty { return "The copies are intact and the files are unchanged since that save." }
        return "The copies are intact. Changed since that save: \(review.changed.joined(separator: ", "))."
    }

    private func verify() {
        guard let backup = selected else { return }
        working = true; message = "Checking hashes…"
        Task {
            do { reviews[backup.id] = try await session.reviewBackup(backup); message = describe(backup) }
            catch { message = error.localizedDescription }
            working = false
        }
    }

    private func restore() {
        guard let backup = selected else { return }
        working = true; message = "Restoring…"
        Task {
            let result = await session.restoreBackup(backup)
            message = result.text; working = false
            if result.done { dismiss() }
        }
    }
}
