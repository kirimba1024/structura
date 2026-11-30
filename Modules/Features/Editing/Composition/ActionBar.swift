import DataEditing
import PixelUI
import SwiftUI

struct ActionBar: View {
    static let width = Appearance.controlHeight * 3 + ApplyModeToggle.width + 112 + Appearance.grid * 8 + EditorSaveButton.width
    @Bindable var session: DocumentSession
    var acceptsAction: () -> Bool = { true }
    var perform: ((EditorCommand) -> Void)?

    var body: some View {
        PlayerActionBar(players: session.players) {
            PixelActionGroup {
                buttons
            }.buttonStyle(PixelButtonStyle(expands: true)).font(Appearance.note)
                .fixedSize().frame(width: Self.width, alignment: .leading)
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
            commandButton(.save).workspaceToolFrame("control.save")
            commandButton(.apply).workspaceToolFrame("control.apply")
            commandButton(.cancel).workspaceToolFrame("control.cancel")
            if let owner = session.applyModeBlockingDocument, owner !== session {
                IconActionButton(
                    "arrow.uturn.backward", title: "Return to unfinished work",
                    detail: "Open “" + owner.title + "” to finish its pending work. This does not apply, cancel or save anything."
                ) {
                    guard acceptsAction() else { return }
                    session.returnToApplyModeBlocker()
                }.workspaceToolFrame("control.apply-mode-owner")
            }
        } else {
            commandButton(.save)
        }
    }

    private func run(_ command: EditorCommand) {
        guard acceptsAction() else { return }
        if let perform { perform(command) } else { command.perform(in: session) }
    }

    @ViewBuilder private func commandButton(_ command: EditorCommand) -> some View {
        if command == .save {
            EditorSaveButton(
                session: session, accessibilityTitle: command.title(in: session), baseHint: command.hint(in: session),
                disabledReason: command.disabledReason(in: session), action: { run(command) })
        } else if command == .apply || command == .cancel {
            let hint = command.hint(in: session).split(separator: "\n", maxSplits: 1).map(String.init)
            TextActionButton(
                command == .apply ? "Apply" : "Cancel", detail: hint.dropFirst().joined(separator: "\n"),
                disabledReason: command.disabledReason(in: session), prominent: command == .apply && command.enabled(in: session), expands: true,
                hint: command.hint(in: session)
            ) { run(command) }.frame(width: command == .apply ? 52 : 60)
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
    static let width: CGFloat = 72
    @Bindable var session: DocumentSession
    let accessibilityTitle: String
    let baseHint: String
    let disabledReason: String?
    let action: () -> Void

    var body: some View {
        let feedback = EditorSaveFeedback(session: session)
        let progress = feedback.progress
        let saving = progress != nil && progress?.snapshot.outcome == nil
        TimelineView(.animation(minimumInterval: 0.2, paused: !saving)) { _ in
            let snapshot = progress?.snapshot
            let step = snapshot?.outcome == nil ? snapshot?.step : nil
            let notice = step == nil ? feedback.notice : nil
            let status = step?.title ?? notice ?? feedback.result
            let hint = baseHint + "\n" + feedback.detail + (status.map { "\n" + $0 } ?? "")
            Button(action: action) {
                HStack(spacing: Appearance.grid) {
                    ActionIcon(EditorCommand.save.symbol).font(.system(size: 16, weight: .medium)).frame(width: 20, height: 20)
                        .overlay(alignment: .topTrailing) {
                            if feedback.unsaved {
                                Circle().fill(.primary).frame(width: 5, height: 5).accessibilityHidden(true)
                            }
                        }
                    Text(EditorCommand.save.title).font(Appearance.note).lineLimit(1)
                }.frame(width: Self.width - Appearance.grid * 2, height: Appearance.controlHeight)
            }.buttonStyle(
                PixelButtonStyle(
                    expands: true, borderColor: notice == nil ? nil : .red,
                    prominent: disabledReason == nil && step == nil && !EditorCommand.apply.enabled(in: session))
            )
            .frame(width: Self.width, height: Appearance.controlHeight).hoverHint(hint).disabled(reason: disabledReason).accessibilityLabel(accessibilityTitle)
            .accessibilityValue(status ?? feedback.detail)
            .overlay(alignment: .bottom) {
                if let step {
                    ProgressView(value: step.fraction).progressViewStyle(.linear).controlSize(.mini)
                        .frame(width: Self.width - 12, height: 3).clipped()
                        .padding(.bottom, 2).allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}
