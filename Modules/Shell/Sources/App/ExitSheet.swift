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
            HStack(spacing: 8) {
                IconActionButton("arrow.uturn.backward",title: "Cancel quit · Esc",detail: "Return to the same document, form and cursor mode. All listed drafts and pending input are kept.",enabled: !session.exit.busy) { session.exit.continueEditing() }.frame(width: Appearance.controlHeight).keyboardShortcut(.cancelAction)
                Spacer(minLength: 8)
                IconActionButton(session.exit.hasUnsavedChanges ? "trash" : "power",title: session.exit.hasUnsavedChanges ? "Discard all and quit" : "Quit",
                                 detail: "Discard the listed document edits, profile input and templates, then quit. Already accepted file writes finish before quitting.",enabled: !session.exit.busy) {
                    session.exit.quit(save: false,discardTemplates: templates)
                }.frame(width: Appearance.controlHeight)
                IconActionButton("square.and.arrow.down",title: templates ? "Save files and quit" : "Save and quit",
                                 detail: templates ? "Write document edits and player profiles, then discard the listed template input and quit." : "Write document edits and player profiles, then quit.",
                                 disabledReason: session.exit.busy ? "Wait for the accepted file writes to finish" : !session.exit.hasUnsavedDocumentChanges ? "No document or player files need saving" : nil) {
                    session.exit.quit(save: true,discardTemplates: templates)
                }.frame(width: Appearance.controlHeight).keyboardShortcut(.defaultAction)
            }.frame(height: Appearance.controlHeight)
        }.padding(20).frame(width: 440).font(Appearance.body).foregroundStyle(Appearance.ink)
            .background(Appearance.paper).buttonStyle(PixelButtonStyle())
    }
}
