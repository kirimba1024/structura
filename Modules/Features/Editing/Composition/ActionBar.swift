import DataEditing
import PixelUI
import SwiftUI

struct ActionBar: View {
    static let width = Appearance.controlHeight * 5 + Appearance.grid * 7 + EditorSaveButton.width
    @Bindable var session: DocumentSession
    var acceptsAction: () -> Bool = { true }
    var perform: ((EditorCommand) -> Void)?

    var body: some View {
        PlayerActionBar(players: session.players) {
            PixelActionGroup {
                buttons
            }.buttonStyle(PixelButtonStyle(expands: true)).font(Appearance.note)
                .fixedSize()
        }
    }

    var unframed: some View {
        PlayerActionBar(players: session.players) {
            HStack(spacing: Appearance.grid) { buttons }.fixedSize().font(Appearance.note)
        }
    }

    @ViewBuilder private var buttons: some View {
        commandButton(.undo)
        commandButton(.redo)
        if let editing = session.editing {
            ApplyModeToggle(editing: editing, session: session, includesApply: false, acceptsAction: acceptsAction)
                .workspaceToolFrame("control.apply-mode")
            if !editing.brushModel.applyImmediately || editing.preview != nil || editing.playerPreview || editing.preparing {
                commandButton(.apply).workspaceToolFrame("control.apply")
                commandButton(.cancel).workspaceToolFrame("control.cancel")
            }
        }
        commandButton(.save)
    }

    private func run(_ command: EditorCommand) {
        guard acceptsAction() else { return }
        if let perform { perform(command) } else { command.perform(in: session) }
    }

    @ViewBuilder private func commandButton(_ command: EditorCommand) -> some View {
        if command == .save {
            EditorSaveButton(
                session: session, title: command.title(in: session), baseHint: command.hint(in: session),
                disabledReason: command.disabledReason(in: session), action: { run(command) })
        } else {
            IconActionButton(command.symbol, hint: command.hint(in: session), disabledReason: command.disabledReason(in: session)) {
                run(command)
            }.accessibilityLabel(command.title(in: session))
        }
    }
}

private struct PlayerActionBar<Content: View>: View {
    @ObservedObject var players: PlayerSession
    @ViewBuilder var content: () -> Content
    var body: some View { content() }
}

private struct EditorSaveButton: View {
    static let width: CGFloat = 120
    @Bindable var session: DocumentSession
    let title: String
    let baseHint: String
    let disabledReason: String?
    let action: () -> Void

    var body: some View {
        let progress = session.editing?.statusModel.saveProgress
        let saving = progress != nil && progress?.snapshot.outcome == nil
        TimelineView(.animation(minimumInterval: 0.2, paused: !saving)) { _ in
            let snapshot = progress?.snapshot
            let notice = session.editing?.saveNotice
            let hint =
                baseHint
                + (saving ? "\n" + (snapshot?.step.title ?? "Saving") : "")
                + (notice.map { "\n" + $0 } ?? "")
            Button(action: action) {
                HStack(spacing: Appearance.grid) {
                    ActionIcon(EditorCommand.save.symbol).font(.system(size: 16, weight: .medium)).frame(width: 20, height: 20)
                    Text(title).font(Appearance.note).lineLimit(1)
                }.frame(width: Self.width - Appearance.grid * 2, height: Appearance.controlHeight)
            }.buttonStyle(PixelButtonStyle(expands: true, borderColor: notice == nil ? nil : .red))
                .frame(width: Self.width, height: Appearance.controlHeight).hoverHint(hint).disabled(reason: disabledReason).accessibilityLabel(title)
                .overlay(alignment: .bottom) {
                    if saving {
                        ProgressView(value: snapshot?.step.fraction).controlSize(.mini).frame(width: Self.width - 12, height: 3).clipped()
                            .padding(.bottom, 2).allowsHitTesting(false)
                    }
                }
        }
    }
}
