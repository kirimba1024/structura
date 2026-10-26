import Document
import Editing
import DataEditing
import PixelUI
import AppKit
import SwiftUI

struct ChangedFilesList {
    let root: URL?
    let written: [String]
    let removed: [String]
    var count: Int { written.count+removed.count }
    var text: String {
        guard let root else { return "" }
        return "Folder: \(root.path)\n\nWritten files:\n"+paths(written)+"\nDeleted files:\n"+paths(removed)
    }

    init(files: [SavedFileChange],root preferredRoot: URL? = nil) {
        guard let first = files.first else { root = nil; written = []; removed = []; return }
        var folder = (preferredRoot ?? first.file.deletingLastPathComponent()).standardizedFileURL
        for change in files {
            while folder.path != "/",!change.file.path.hasPrefix(folder.path+"/") { folder = folder.deletingLastPathComponent() }
        }
        root = folder
        let prefix = folder.path == "/" ? "/" : folder.path+"/"
        let changes = SavedFileChange.merging([],with: files)
        written = changes.filter { !$0.removed }.map { String($0.file.path.dropFirst(prefix.count)) }
        removed = changes.filter(\.removed).map { String($0.file.path.dropFirst(prefix.count)) }
    }

    func paths(_ values: [String]) -> String { values.isEmpty ? "" : values.joined(separator: "\n")+"\n" }
}

struct DocumentChangedFilesPanel: View {
    @Bindable var editing: EditingSession
    @ObservedObject var players: PlayerSession

    var body: some View {
        ChangedFilesPanel(list: ChangedFilesList(files: SavedFileChange.merging(editing.statusModel.savedFiles,with: players.savedFiles),
            root: players.world ?? editing.structure?.file.deletingLastPathComponent()))
    }
}

struct ChangedFilesPanel: View {
    let list: ChangedFilesList

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            HStack(spacing: 4) {
                Text("Changed files · \(list.count)").lineLimit(1).hoverHint("Files written or removed by accepted edits in this session. Paths are relative to the displayed folder.")
                Spacer(minLength: 4)
                IconActionButton("doc.on.doc",title:"Copy list",detail:"Copy the saved file list, including its folder and written or removed paths. Files stay unchanged.") { copy(list.text) }.disabled(list.count == 0)
            }
            if let root = list.root {
                Text(root.path).font(Appearance.note).textSelection(.enabled).lineLimit(2).hoverHint(root.path+"\nFiles saved in this document session. Paths are relative to this folder.")
                ContentSizedScrollView(maximumHeight: 240) {
                    VStack(alignment: .leading,spacing: 8) {
                        if !list.written.isEmpty { group("Written",paths: list.written) }
                        if !list.removed.isEmpty { group("Deleted",paths: list.removed) }
                    }.frame(maxWidth: .infinity,alignment: .leading)
                }
                if !list.removed.isEmpty { PanelNote("Remove deleted files from the server separately when transferring this world.") }
            }
        }.font(Appearance.body).buttonStyle(PixelButtonStyle()).padding(8).background(Appearance.paper).border(Appearance.muted,width: 1)
    }

    private func group(_ title: String,paths: [String]) -> some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                Text("\(title) · \(paths.count)")
                Spacer(minLength: 4)
                IconActionButton("doc.on.doc",title:"Copy paths",detail:"Copy these paths relative to the displayed folder. Files stay unchanged.") { copy(list.paths(paths)) }
            }
            LazyVStack(alignment: .leading,spacing: 0) {
                ForEach(paths,id: \.self) { path in
                    Text(path).font(Appearance.note).textSelection(.enabled)
                        .fixedSize(horizontal: false,vertical: true).frame(maxWidth: .infinity,alignment: .leading)
                }
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text,forType: .string)
    }
}

struct ChangedFilesButton: View {
    let session: DocumentSession
    @Bindable var editing: EditingSession
    @ObservedObject var players: PlayerSession

    var body: some View {
        let count = SavedFileChange.merging(editing.statusModel.savedFiles,with: players.savedFiles).count
        if count > 0 {
            IconActionButton("doc.text",title:"Files \(count)",detail:"Show the files changed by Save in this document session, including saved player profiles.") { session.openTools(.files) }
        }
    }
}
