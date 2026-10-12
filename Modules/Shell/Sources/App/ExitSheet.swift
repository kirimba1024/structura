import DataEditing
import PixelUI
import SwiftUI

struct ExitSheet: View {
    @Bindable var session: DocumentSession
    @ObservedObject private var players: PlayerSession

    init(session: DocumentSession) { self.session = session; players = session.applicationRoot.players }

    var body: some View {
        VStack(alignment: .leading,spacing: 16) {
            Text("Quit Structura?").font(Appearance.title)
            Text(session.exit.hasUnsavedChanges ? "Save your changes before quitting?" : "The documents have no unsaved changes.")
                .fixedSize(horizontal: false,vertical: true)
            if session.exit.busy { ProgressView(session.exit.progress).font(Appearance.note) }
            if !session.exit.error.isEmpty { Text(session.exit.error).foregroundStyle(.red).fixedSize(horizontal: false,vertical: true) }
            HStack(spacing: 8) {
                Button("Cancel") { session.exit.continueEditing() }.keyboardShortcut(.cancelAction).disabled(session.exit.busy)
                Spacer(minLength: 8)
                Button(session.exit.hasUnsavedChanges ? "Don't Save" : "Quit") { session.exit.quit(save: false) }
                Button("Save and quit") { session.exit.quit(save: true) }.keyboardShortcut(.defaultAction)
                    .disabled(session.exit.busy || !session.exit.hasUnsavedChanges)
            }
        }.padding(20).frame(width: 440).font(Appearance.body).foregroundStyle(Appearance.ink)
            .background(Appearance.paper).buttonStyle(PixelButtonStyle())
    }
}
