import DataEditing
import PixelUI
import SwiftUI

struct ExitSheet: View {
    @Bindable var session: DocumentSession
    @ObservedObject private var players: PlayerSession
    @ObservedObject private var copyPlayers: PlayerSession

    init(session: DocumentSession) {
        self.session = session; players = session.applicationRoot.players
        copyPlayers = session.workshop.editor?.players ?? session.applicationRoot.players
    }

    var body: some View {
        let pending = session.application.pendingChanges,templates = !session.exit.modifiedTemplates.isEmpty
        VStack(alignment: .leading,spacing: 12) {
            Text("Quit Structura?").font(Appearance.title)
            ScrollView {
                VStack(alignment: .leading,spacing: 8) {
                    Text(pending.isEmpty ? "The documents have no unsaved changes." : "Unsaved changes · \(pending.count)")
                        .fixedSize(horizontal: false,vertical: true)
                    ForEach(pending) { change in
                        VStack(alignment: .leading,spacing: 2) {
                            Text(change.title).lineLimit(1).hoverHint(change.title)
                            Text(change.detail).font(Appearance.note).lineLimit(1).hoverHint(change.detail)
                        }.frame(maxWidth: .infinity,alignment: .leading)
                    }
                    if session.exit.busy { ProgressView(session.exit.progress).font(Appearance.note) }
                    if !session.exit.error.isEmpty { Text(session.exit.error).foregroundStyle(.red).fixedSize(horizontal: false,vertical: true) }
                }.frame(maxWidth: .infinity,alignment: .leading)
            }.frame(maxHeight: templates ? 200 : 128)
            if templates {
                VStack(spacing: 8) {
                    if session.exit.hasUnsavedDocumentChanges {
                        Button("Save files, discard templates, and quit") { session.exit.quit(save: true,discardTemplates: true) }
                            .disabled(session.exit.busy)
                            .hoverHint("Save files and quit\nWrite document edits and player profiles, then discard the listed template input and quit.")
                    }
                    Button("Discard all and quit") { session.exit.quit(save: false,discardTemplates: true) }.disabled(session.exit.busy)
                        .hoverHint("Discard all and quit\nDiscard the listed document edits, profile input and templates. Already accepted file writes finish before quitting.")
                    Button("Cancel") { session.exit.continueEditing() }.keyboardShortcut(.cancelAction).disabled(session.exit.busy)
                }.buttonStyle(PixelButtonStyle(expands: true)).frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 8) {
                    Button("Cancel") { session.exit.continueEditing() }.keyboardShortcut(.cancelAction).disabled(session.exit.busy)
                    Spacer(minLength: 8)
                    Button(session.exit.hasUnsavedChanges ? "Don't Save" : "Quit") { session.exit.quit(save: false) }
                    Button("Save and quit") { session.exit.quit(save: true) }.keyboardShortcut(.defaultAction)
                        .disabled(session.exit.busy || !session.exit.hasUnsavedChanges)
                }
            }
        }.padding(20).frame(width: 440).font(Appearance.body).foregroundStyle(Appearance.ink)
            .background(Appearance.paper).buttonStyle(PixelButtonStyle())
    }
}
