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
        let opening = session.openingOverWorkspace ?? session.workshop.opening ?? session
        WorkspaceSplitView(shown: panelShown, preferredWidth: session.preferences.sidebarWidth, resized: { width in session.preferences.sidebarWidth = width })
        {
            workspace(opening: opening)
        } panel: {
            if !session.isLocalWorkspace, session.editing != nil, !session.workshop.isJigsawRoom {
                GeometryReader { geometry in
                    WorkspaceMaps(session: session, height: geometry.size.height, width: geometry.size.width)
                        .hoverHintsEnabled(panelShown)
                }
            }
        }.font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle())
            .overlay(alignment: .topLeading) {
                if opening !== session || session.editing == nil, opening.openingStage != nil, opening.openingFailure == nil {
                    OpeningProgressNotice(session: opening).frame(width: 360).padding(16)
                }
            }
            .overlay(alignment: .top) {
                if let failure = opening.openingFailure {
                    OpeningFailureNotice(session: session, opening: opening, failure: failure).frame(maxWidth: 480).padding(.horizontal, 12).padding(.top, 56)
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
                let opening = session.workshop.opening ?? session.openingOverWorkspace ?? session
                if opening.openingStage != nil { opening.cancelOpening() } else { session.escapeWorkspace() }
            }
            .onChange(of: session.client) { _, client in
                if client != nil, session.editing == nil, session.isolatedDocument == nil, !session.workshop.active, session.openingStage == nil {
                    session.workshop.createEmpty()
                }
            }

    }

    private var panelShown: Bool {
        session.sidePanelsShown && !session.isLocalWorkspace && session.editing != nil && session.openingStage == nil && !session.workshop.isJigsawRoom
            && !session.maps.shown
            && !session.atlasShown
    }

    private func workspace(opening: DocumentSession) -> some View {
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
            } else if session.toolWorkspace == .wiki, session.openingStage == nil {
                GeometryReader { geometry in
                    WikiWorkspace(session: session, editing: nil, height: max(320, geometry.size.height - 32)).padding(16)
                }
            } else if session.editing != nil {
                ViewportHost(session: session)
                Appearance.highlight.opacity(0.4).allowsHitTesting(false)
                OpeningProgressNotice(session: session).frame(width: 360).padding(16)
            } else {
                Appearance.paper
                if !session.workshop.preparingEditor, opening.openingStage == nil, opening.openingFailure == nil {
                    emptyEditor
                }
            }
        }
    }

    private var emptyEditor: some View {
        VStack(spacing: 8) {
            if session.client == nil {
                Text("Choose an installed Minecraft Java client to prepare the editor.").font(Appearance.note)
                TextActionButton("Choose Minecraft client…", symbol: CommandIcon.open.symbol, detail: "Use textures and models from an installed client.") {
                    session.chooseClient()
                }.disabled(reason: session.application.clientChangeUnavailable)
            } else {
                TextActionButton("New structure", symbol: CommandIcon.newStructure.symbol, detail: "Open an empty structure in Isolate.") {
                    session.workshop.createEmpty()
                }
            }
            IssuesButton(log: session.issues) { session.sheet = .issues }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

}

struct OpeningFailureNotice: View {
    let session: DocumentSession
    let opening: DocumentSession
    let failure: DocumentOpenFailure

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ActionIcon("exclamationmark.triangle")
                Text("Could not open " + failure.name).font(Appearance.body).lineLimit(2)
                Spacer(minLength: 0)
                Button {
                    opening.dismissOpeningFailure()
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
                    opening.retryOpening()
                } label: {
                    ActionLabel("Retry", symbol: "arrow.clockwise")
                }
                .hoverHint("Retry\nOpen the same file again. Your current document stays available if opening fails.")
                Button {
                    opening.browseOpening(failure.id)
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
