import DataEditing
import PixelUI
import SwiftUI

struct ExitSheet: View {
    @Bindable var session: DocumentSession
    @ObservedObject private var players: PlayerSession
    @ObservedObject private var copyPlayers: PlayerSession

    init(session: DocumentSession) {
        self.session = session
        players = session.applicationRoot.players
        copyPlayers = session.workshop.editor?.players ?? session.applicationRoot.players
    }

    var body: some View {
        let pending = session.application.pendingChanges
        let templates = !session.exit.modifiedTemplates.isEmpty
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Quit Structura?").font(Appearance.title)
                Spacer(minLength: 0)
                IconActionButton(
                    CommandIcon.cancel.symbol, title: "Continue editing · Esc", detail: "Close this dialog and return to the current document.",
                    enabled: !session.exit.busy
                ) { session.exit.continueEditing() }
                .keyboardShortcut(.cancelAction)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(pending.isEmpty ? "All changes saved." : "Unsaved changes · \(pending.count)").font(Appearance.note)
                ContentSizedScrollView(maximumHeight: 240) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(pending) { change in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(change.title).lineLimit(1).hoverHint(change.title)
                                Text(change.detail).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(2)
                            }
                        }
                    }
                }
                if session.exit.busy { ProgressView(session.exit.progress).font(Appearance.note) }
                if !session.exit.error.isEmpty {
                    Text(session.exit.error).font(Appearance.note).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Button {
                    session.exit.saveFiles()
                } label: {
                    ActionLabel("Save", symbol: CommandIcon.save.symbol)
                }
                .disabled(session.exit.busy || !session.exit.hasUnsavedDocumentChanges)
                .hoverHint("Save\nWrite document and player changes. This dialog stays open.")
                .keyboardShortcut(.defaultAction)
                .background {
                    Button("Save") { session.exit.saveFiles() }
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(session.exit.busy || !session.exit.hasUnsavedDocumentChanges)
                        .hidden()
                }
                Button(role: pending.isEmpty ? nil : .destructive) {
                    session.exit.quit(save: false, discardTemplates: templates)
                } label: {
                    ActionLabel("Quit", symbol: CommandIcon.quit.symbol)
                }
                .disabled(session.exit.busy)
                .hoverHint(
                    pending.isEmpty
                        ? "Quit\nClose Structura."
                        : "Quit\nDiscard the listed pending changes and close Structura. Accepted writes finish first.")
                Button(role: pending.isEmpty ? nil : .destructive) {
                    session.exit.mainMenu(discardTemplates: templates)
                } label: {
                    ActionLabel("Main menu", symbol: CommandIcon.mainMenu.symbol)
                }
                .disabled(session.exit.busy || !session.exit.canReturnToMainMenu)
                .hoverHint(
                    pending.isEmpty
                        ? "Main menu\nClose the open documents and return to the start screen. Structura stays open."
                        : "Main menu\nDiscard the listed pending changes and return to the start screen. Accepted writes finish first; Structura stays open."
                )
                Spacer(minLength: 0)
            }.buttonStyle(.bordered).controlSize(.regular)
        }.padding(16).frame(width: 360).font(Appearance.body).foregroundStyle(Appearance.ink)
            .background(Appearance.paper)
    }
}
