import SwiftUI

struct ExitSheet: View {
    @ObservedObject var session: EditorSession

    var body: some View {
        VStack(alignment: .leading,spacing: 16) {
            Text("Quit Structura?").font(Appearance.title)
            Text(session.editing?.isDirty == true ? "Save your changes before quitting?" : "The document has no unsaved changes.")
                .fixedSize(horizontal: false,vertical: true)
            if session.exitBusy { ProgressView("Saving changes…").font(Appearance.note) }
            if !session.exitError.isEmpty { Text(session.exitError).foregroundStyle(.red).fixedSize(horizontal: false,vertical: true) }
            HStack(spacing: 8) {
                Button("Continue") { session.continueEditing() }.keyboardShortcut(.cancelAction).disabled(session.exitBusy)
                Spacer(minLength: 8)
                Button("Quit") { session.quit(save: false) }
                Button("Save and quit") { session.quit(save: true) }.keyboardShortcut(.defaultAction)
                    .disabled(session.exitBusy || session.editing?.isDirty != true)
            }
        }.padding(20).frame(width: 440).font(Appearance.body).foregroundStyle(Appearance.ink)
            .background(Appearance.paper).buttonStyle(PixelButtonStyle())
    }
}
