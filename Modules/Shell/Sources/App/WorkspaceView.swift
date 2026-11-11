import AppKit
import DataUI
import Meshing
import PixelUI
import Streaming
import SwiftUI

struct Crosshair: View {
    var body: some View {
        ZStack {
            Rectangle().frame(width: 16, height: 2)
            Rectangle().frame(width: 2, height: 16)
        }
        .foregroundStyle(.white).shadow(color: .black.opacity(0.7), radius: 0, x: 1, y: 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct WorkspaceView: View {
    @Bindable var session: DocumentSession

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if let editing = session.editing, session.openingStage == nil {
                    Group {
                        if session.workshop.isJigsawRoom, session.application.jigsaw.graphExpanded || !session.editsJigsawPart {
                            JigsawRoomView(session: session)
                        } else if session.modelStudyShown {
                            ModelStudyWorkspace(session: session, editing: editing, projections: editing.projections)
                        } else {
                            WorkspaceOverlays(session: session, editing: editing)
                        }
                    }.hoverHintsEnabled(!session.maps.shown && !session.atlasShown)
                    if !session.workshop.isJigsawRoom {
                        switch session.destination {
                        case .scene: EmptyView()
                        case .map, .atlas: MapWorkspace(session: session)
                        case .tools, .data: EmptyView()
                        }
                    }
                } else {
                    ViewportHost(session: session)
                    if session.editing == nil {
                        welcome
                    } else {
                        Appearance.highlight.opacity(0.4).allowsHitTesting(false)
                        OpeningProgressNotice(session: session).frame(width: 360).padding(16)
                    }
                }
            }
        }.font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle()).disclosureGroupStyle(
            PixelDisclosureStyle()
        )
        .overlay(alignment: .top) {
            if session.editing != nil, let failure = session.openingFailure {
                OpeningFailureNotice(session: session, failure: failure).frame(maxWidth: 480).padding(.horizontal, 12).padding(.top, 56)
            }
        }
        .hoverHints().background(WorkspaceToolbarAttachment(session: session).frame(width: 0, height: 0))
        .hintPopover(isPresented: $session.templateFieldsShown) {
            if let editing = session.editing { TemplateFieldsPanel(session: session, editing: editing, individual: session.individual) }
        }
        .environment(\.openURL, OpenURLAction { url in session.openWikiURL(url) ? .handled : .systemAction })
        .onExitCommand {
            let opening = session.workshop.opening ?? session
            if opening.openingStage != nil { opening.cancelOpening() } else { session.escapeWorkspace() }
        }

    }

    var welcome: some View { WelcomeScreen(session: session) }

}

struct OpeningFailureNotice: View {
    let session: DocumentSession
    let failure: DocumentOpenFailure

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ActionIcon("exclamationmark.triangle")
                Text("Could not open " + failure.name).font(Appearance.body).lineLimit(2)
                Spacer(minLength: 0)
                Button {
                    session.dismissOpeningFailure()
                } label: {
                    ActionIcon("xmark")
                }
                .frame(width: 28).accessibilityLabel("Dismiss opening error").hoverHint("Dismiss opening error\nKeep the current document and return to work.")
            }
            Text(failure.message).font(Appearance.note).lineLimit(5).textSelection(.enabled).hoverHint(failure.message)
            PixelActionGroup {
                IconActionButton(
                    "arrow.clockwise", title: "Retry",
                    detail: "Retry opening the document that failed. The previous document remains available if opening fails again."
                ) { session.retryOpening() }
                IconActionButton(
                    "folder", title: "Browse…",
                    detail: "Choose another world or structure to open. The previous document stays available until opening succeeds."
                ) { session.chooseWorld() }.accessibilityLabel("Choose another file")
                IconActionButton(
                    "exclamationmark.triangle", title: "Details", detail: "Open Issues for the reason opening failed and available recovery details."
                ) { session.sheet = .issues }
            }.buttonStyle(PixelButtonStyle(expands: true))
        }.padding(12).foregroundStyle(Appearance.ink).background(Appearance.paper).border(Appearance.muted)
    }
}
