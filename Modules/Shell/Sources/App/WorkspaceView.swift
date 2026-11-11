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
        WorkspaceSplitView(shown: panelShown, preferredWidth: session.preferences.sidebarWidth, resized: { width in session.preferences.sidebarWidth = width })
        {
            workspace
        } panel: {
            if session.editing != nil, !session.workshop.isJigsawRoom {
                GeometryReader { geometry in
                    WorkspaceMaps(session: session, height: geometry.size.height, width: geometry.size.width, active: panelShown)
                        .hoverHintsEnabled(panelShown)
                }
            }
        }.font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle())
            .overlay(alignment: .top) {
                if session.editing != nil, let failure = session.openingFailure {
                    OpeningFailureNotice(session: session, failure: failure).frame(maxWidth: 480).padding(.horizontal, 12).padding(.top, 56)
                }
            }
            .hoverHints()
            .background(WorkspaceToolbarAttachment(session: session).frame(width: 0, height: 0))
            .background(EditorHistoryInput(session: session))
            .hintPopover(isPresented: $session.templateFieldsShown) {
                if let editing = session.editing { TemplateFieldsPanel(session: session, editing: editing, individual: session.individual) }
            }
            .environment(\.openURL, OpenURLAction { url in session.openWikiURL(url) ? .handled : .systemAction })
            .environment(
                \.resourceIconFailure,
                { identifier, message in
                    session.issues.report("Unable to prepare \(identifier): \(message)", code: "resource.icon")
                }
            )
            .dropDestination(for: URL.self) { files, _ in
                guard files.count == 1, let file = files.first,
                    file.hasDirectoryPath || ["structurajigsaw", "zip"].contains(file.pathExtension.lowercased())
                else { return false }
                session.applicationRoot.openJigsawFile(file)
                return true
            }
            .onExitCommand {
                let opening = session.workshop.opening ?? session
                if opening.openingStage != nil { opening.cancelOpening() } else { session.escapeWorkspace() }
            }

    }

    private var panelShown: Bool {
        session.sidePanelsShown && session.editing != nil && session.openingStage == nil && !session.workshop.isJigsawRoom && !session.maps.shown
            && !session.atlasShown
    }

    private var workspace: some View {
        ZStack(alignment: .topLeading) {
            if session.workshop.isJigsawRoom {
                JigsawRoomView(session: session).hoverHintsEnabled(true)
                    .onGeometryChange(for: CGSize.self) {
                        $0.size
                    } action: {
                        session.sceneViewportSize = $0
                    }
            } else if let editing = session.editing, session.openingStage == nil {
                WorkspaceOverlays(session: session, editing: editing).hoverHintsEnabled(!session.maps.shown && !session.atlasShown)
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
            ContentSizedScrollView(maximumHeight: 120) {
                Text(failure.message).font(Appearance.note).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).hoverHint(failure.details)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            PixelActionGroup {
                Button {
                    session.retryOpening()
                } label: {
                    ActionLabel("Retry", symbol: "arrow.clockwise")
                }
                .hoverHint("Retry\nOpen the same file again. Your current document stays available if opening fails.")
                Button {
                    session.chooseWorld()
                } label: {
                    ActionLabel("Browse…", symbol: "folder")
                }
                .accessibilityLabel("Choose another file")
                .hoverHint("Browse…\nChoose another world or structure. Your current document stays available until opening succeeds.")
                Button {
                    session.sheet = .issues
                } label: {
                    ActionLabel("Details", symbol: "info.circle")
                }
                .hoverHint("Details\nOpen Issues for the original error and recovery details.")
            }.buttonStyle(PixelButtonStyle(expands: true))
        }.padding(12).foregroundStyle(Appearance.ink).background(Appearance.paper).border(Appearance.muted)
    }
}
