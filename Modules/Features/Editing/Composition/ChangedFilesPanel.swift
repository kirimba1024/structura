import AppKit
import DataEditing
import DataUI
import Document
import Editing
import PixelUI
import SwiftUI

struct ChangedFilesList {
    let root: URL?
    let written: [String]
    let removed: [String]
    var count: Int { written.count + removed.count }
    var text: String {
        guard let root else { return "" }
        return "Folder: \(root.path)\n\nWritten files:\n" + paths(written) + "\nDeleted files:\n" + paths(removed)
    }

    init(files: [SavedFileChange], root preferredRoot: URL? = nil) {
        let changes = SavedFileChange.merging([], with: files)
        guard let first = changes.first else {
            root = nil
            written = []
            removed = []
            return
        }
        var folder = (preferredRoot ?? first.file.deletingLastPathComponent()).standardizedFileURL
        for change in changes {
            while folder.path != "/", !change.file.path.hasPrefix(folder.path + "/") { folder = folder.deletingLastPathComponent() }
        }
        root = folder
        let prefix = folder.path == "/" ? "/" : folder.path + "/"
        written = changes.filter { !$0.removed }.map { String($0.file.path.dropFirst(prefix.count)) }
        removed = changes.filter(\.removed).map { String($0.file.path.dropFirst(prefix.count)) }
    }

    func paths(_ values: [String]) -> String { values.isEmpty ? "" : values.joined(separator: "\n") + "\n" }
}

struct DocumentChangedFilesPanel: View {
    @Bindable var editing: EditingSession
    @ObservedObject var players: PlayerSession
    var scrolls = true

    var list: ChangedFilesList {
        ChangedFilesList(
            files: editing.statusModel.savedFiles + players.savedFiles,
            root: players.world ?? editing.structure?.storageFile.deletingLastPathComponent())
    }

    var body: some View {
        ChangedFilesPanel(list: list, scrolls: scrolls)
    }
}

struct ChangedFilesReport: View {
    @Bindable var editing: EditingSession
    let session: DocumentSession
    var maximumHeight: CGFloat = 400

    var messages: [String] {
        let notice = editing.saveNotice
        let message = editing.statusModel.fileMessage
        return [notice, message.isEmpty || message == notice ? nil : message].compactMap { $0 }
    }

    var body: some View {
        ContentSizedScrollView(maximumHeight: maximumHeight) {
            VStack(alignment: .leading, spacing: Appearance.grid) {
                ForEach(messages, id: \.self) { PanelNote($0).textSelection(.enabled) }
                DocumentChangedFilesPanel(editing: editing, players: session.players, scrolls: false)
            }.padding(Appearance.panelPadding)
        }
    }
}

struct ChangedFilesPanel: View {
    let list: ChangedFilesList
    var scrolls = true
    var pasteboard: NSPasteboard = .general
    @State private var pageIndex = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("Changed files · \(list.count)").lineLimit(1).hoverHint(
                    "Files written or removed by accepted edits in this session. Paths are relative to the displayed folder.")
                Spacer(minLength: 4)
                IconActionButton(
                    "doc.on.doc", title: "Copy list",
                    detail: "Copy the saved file list, including its folder and written or removed paths. Files stay unchanged."
                ) { copyList() }.disabled(list.count == 0)
            }
            if let root = list.root {
                Text(root.path).font(Appearance.note).textSelection(.enabled).lineLimit(2).hoverHint(
                    root.path + "\nFiles saved in this document session. Paths are relative to this folder.")
                if scrolls { ContentSizedScrollView(maximumHeight: 240) { paths } } else { paths }
                if !list.removed.isEmpty { PanelNote("Remove deleted files from the server separately when transferring this world.") }
            }
        }.font(Appearance.body).buttonStyle(PixelButtonStyle()).padding(8).background(Appearance.paper).border(Appearance.muted, width: 1)
    }

    private var paths: some View {
        let page = ListPage(index: pageIndex, total: list.count, size: 8)
        let written = page.rows.clamped(to: 0..<list.written.count)
        let deleted = page.rows.clamped(to: list.written.count..<list.count)
        let offset = list.written.count
        return VStack(alignment: .leading, spacing: 8) {
            if !list.written.isEmpty { group("Written", paths: list.written, showing: list.written[written]) }
            if !list.removed.isEmpty {
                group("Deleted", paths: list.removed, showing: list.removed[(deleted.lowerBound - offset)..<(deleted.upperBound - offset)])
            }
            ListPageControls(page, subject: "changed files") { pageIndex = $0 }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: page.index) { _, value in pageIndex = value }
    }

    private func group(_ title: String, paths: [String], showing: ArraySlice<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("\(title) · \(paths.count)")
                Spacer(minLength: 4)
                IconActionButton("doc.on.doc", title: "Copy paths", detail: "Copy these paths relative to the displayed folder. Files stay unchanged.") {
                    copyPaths(paths)
                }
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(showing, id: \.self) { path in
                    Text(path).font(Appearance.note).textSelection(.enabled)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading).hoverHint(path)
                }
            }
        }
    }

    func copyList() { copy(list.text) }

    func copyPaths(_ paths: [String]) { copy(list.paths(paths)) }

    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
