import Analysis
import PixelUI
import SwiftUI

struct ProjectionPanel: View {
    static let width = Appearance.panelWidth
    static let defaultPreviewHeight: CGFloat = 200
    static let noteHeight: CGFloat = 36
    static let height = Appearance.panelPadding*2+Appearance.controlHeight+defaultPreviewHeight+noteHeight+Appearance.grid*2
    @ObservedObject var projections: ProjectionSession
    let session: DocumentSession
    var panelWidth: CGFloat = Self.width
    var previewHeight: CGFloat = defaultPreviewHeight
    var allowsExpansion = true
    var allowsRotation = true
    var compact = false
    var showsHeader = true

    var body: some View {
        VStack(alignment: .leading,spacing: Appearance.grid) {
            if showsHeader {
                HStack(spacing: Appearance.grid) {
                    Text("3D preview").font(Appearance.note).lineLimit(1)
                    Spacer(minLength: 0)
                    controls
                }.frame(height: Appearance.controlHeight)
            }
            ZStack {
                if projections.model != nil { SelectionModelView(session: session,projections: projections,allowsRotation: allowsRotation) }
            }.frame(width: max(1,panelWidth-Appearance.panelPadding*2),height: previewHeight).clipped().border(Appearance.muted,width: 1)
                .overlay(alignment: .topLeading) { if projections.running { ProgressView().controlSize(.mini).padding(Appearance.grid) } }
                .overlay(alignment: .bottomLeading) {
                    if compact,!projections.status.isEmpty {
                        Text(projections.status.components(separatedBy: " · ").first ?? projections.status).font(.system(size: 10)).lineLimit(1)
                            .padding(2).background(Appearance.paper.opacity(0.9)).padding(Appearance.grid).allowsHitTesting(false)
                    }
                }
            if !compact {
                ScrollView { PanelNote(!allowsRotation ? "Scroll or pinch to zoom · Reset view restores the camera" : projections.status) }
                    .frame(height: Self.noteHeight)
            }
        }.font(Appearance.body).padding(Appearance.panelPadding).frame(width: panelWidth,height: panelHeight,alignment: .leading)
            .background(Appearance.paper).onAppear { projections.mode = .model }
    }

    var controls: some View {
        ProjectionControls(projections: projections,session: session,panelWidth: panelWidth,allowsExpansion: allowsExpansion,compact: compact)
    }

    private var panelHeight: CGFloat {
        Appearance.panelPadding*2+previewHeight+(showsHeader ? Appearance.controlHeight+Appearance.grid : 0)+(compact ? 0 : Self.noteHeight+Appearance.grid)
    }
}

struct ProjectionControls: View {
    @ObservedObject var projections: ProjectionSession
    let session: DocumentSession
    let panelWidth: CGFloat
    let allowsExpansion: Bool
    let compact: Bool

    var body: some View {
        HStack(spacing: Appearance.grid) {
            if panelWidth <= ProjectionPanel.width,allowsExpansion {
                Button {
                    projections.rotationPaused = true
                    if session.isWorkshop { session.showWorkspace(.scene); session.frameSelection() }
                    else { session.isolateSelection() }
                } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .frame(width: Appearance.controlHeight).disabled(!session.canIsolateSelection)
                    .hoverHint(session.isWorkshop ? "Inspect in scene\nFrame the selected object in this separate structure." : "Inspect in Isolate\nOpen an independent structure copy to orbit, zoom and edit. The original document stays unchanged.")
                    .accessibilityLabel("Inspect in Isolate")
            }
            Button { projections.orbit = ModelOrbit() } label: { Image(systemName: "arrow.counterclockwise") }
                .frame(width: Appearance.controlHeight).hoverHint("Reset view\nRestore the preview camera and zoom without changing the object.").accessibilityLabel("Reset view")
            Button { projections.rotationPaused.toggle() } label: { Image(systemName: projections.rotationPaused ? "play.fill" : "pause.fill") }
                .frame(width: Appearance.controlHeight).hoverHint(projections.rotationPaused ? "Resume preview rotation\nTurn the preview automatically. The saved object stays unchanged." : "Pause preview rotation\nKeep the preview still for inspection. Drag can still turn it by hand.")
                .accessibilityLabel(projections.rotationPaused ? "Resume rotation" : "Pause rotation")
        }.frame(height: Appearance.controlHeight)
    }
}
