import DataEditing
import PixelUI
import SwiftUI

struct ActionBar: View {
    static let width = Appearance.controlHeight*3+Appearance.grid*2
    @Bindable var session: DocumentSession

    var body: some View {
        PlayerActionBar(players: session.players) {
            HStack(spacing: Appearance.grid) {
                commandButton(session.activeDataContext == nil ? EditorCommand.primary(in: session) : .undo)
                commandButton(.redo)
                commandButton(.save)
            }.buttonStyle(PixelButtonStyle(expands: true)).font(Appearance.note)
                .frame(width: Self.width,height: Appearance.controlHeight)
        }
    }

    private func commandButton(_ command: EditorCommand) -> some View {
        IconActionButton(command.symbol,hint: command.hint(in: session),disabledReason: command.disabledReason(in: session)) {
            command.perform(in: session)
        }.accessibilityLabel(command.title(in: session))
    }
}

private struct PlayerActionBar<Content: View>: View {
    @ObservedObject var players: PlayerSession
    @ViewBuilder var content: () -> Content
    var body: some View { content() }
}
