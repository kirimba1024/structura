import Analysis
import Editing
import PixelUI
import SwiftUI

@MainActor struct WorkspaceSelectionLayout {
    static let hudWidth: CGFloat = 160
    let model: CGRect
    let toolbarWidth: CGFloat

    init(size: CGSize, rightInset: CGFloat, selectionShown: Bool = true) {
        let right = max(8, size.width - rightInset - 8)
        let width = min(240, max(36, right - 8 - Self.hudWidth - 16 - ActionBar.width))
        model = CGRect(x: right - Self.hudWidth - 8 - width, y: 8, width: width, height: min(180, max(96, width * 0.85)))
        toolbarWidth = max(1, selectionShown ? model.minX - 16 : right - Self.hudWidth - 16)
    }
}

struct WorkspaceSelectionOverlay: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Bindable var projections: ProjectionSession
    let modelSize: CGSize

    static func hasSelection(in session: DocumentSession, editing: EditingSession) -> Bool {
        editing.selectionRequest != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil
    }

    var body: some View {
        ZStack {
            if projections.model != nil {
                SelectionModelView(session: session, projections: projections, transparentBackground: true)
            }
            if projections.running {
                ProgressView().controlSize(.small).accessibilityLabel("Preparing selected model")
            } else if projections.failure != nil || projections.model == nil {
                Text(projections.failure ?? projections.status).font(Appearance.note).foregroundStyle(projections.failure == nil ? Appearance.ink : Color.red)
                    .fixedSize(horizontal: false, vertical: true).padding(8).background(Appearance.paper.opacity(0.9))
            }
        }.frame(width: modelSize.width, height: modelSize.height)
            .background {
                Rectangle().fill(
                    LinearGradient(
                        colors: [Color(white: 0.88).opacity(0.60), Color(white: 0.10).opacity(0.52)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .mask(
                    RadialGradient(
                        stops: [.init(color: .white, location: 0.82), .init(color: .clear, location: 1)],
                        center: .center, startRadius: 0, endRadius: max(modelSize.width, modelSize.height) * 0.7))
            }.clipped().accessibilityLabel("Selected object model")
            .workspaceToolFrame("overlay.selection.model")
            .hoverHint(projections.status)
            .overlay(alignment: .topTrailing) {
                PixelActionGroup {
                    ForEach(InspectorPage.available(in: session, editing: editing).filter { $0 != .model }, id: \.self) { page in
                        let selected = session.toolControlsShown && session.selectionInspectorPage == page
                        IconActionButton(
                            page.symbol, title: page.title, detail: selected ? "Click again to return to the 3D preview." : page.detail,
                            enabled: session.canChangeEditorMode, selected: selected
                        ) { session.openSelectionInspector(page) }
                    }
                    ProjectionControls(projections: projections, session: session, panelWidth: modelSize.width, allowsExpansion: false, compact: true)
                }.fixedSize().workspaceToolFrame("preview").padding(Appearance.grid)
                    .environment(\.pixelButtonSurfaceOpacity, 0.22)
            }
            .allowsHitTesting(!session.isFlying)
            .environment(\.pixelOverlayControls, true).environment(\.workspaceToolFrameScope, "overlay.selection.controls.")
            .onAppear { projections.mode = .model }
    }
}
