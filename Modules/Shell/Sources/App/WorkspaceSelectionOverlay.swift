import Analysis
import Editing
import PixelUI
import SwiftUI
import WorldModel

@MainActor struct WorkspaceSelectionLayout {
    static let hudWidth: CGFloat = 160
    let model: CGRect

    init(size: CGSize, rightInset: CGFloat) {
        let right = max(8, size.width - rightInset - 8)
        let available = right - Self.hudWidth - 24
        let width = min(240, max(36, max(min(164, available), available - 720)))
        model = CGRect(x: right - Self.hudWidth - 8 - width, y: 8, width: width, height: min(180, max(96, width * 0.85)))
    }
}

struct WorkspaceSelectionOverlay: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Bindable var projections: ProjectionSession
    let modelSize: CGSize

    static func hasSelection(in session: DocumentSession, editing: EditingSession) -> Bool {
        if editing.isStamping || editing.preview?.isPlacement == true && editing.preview?.placement?.source == nil { return false }
        return editing.selectionRequest != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil
    }

    var body: some View {
        ZStack {
            if projections.model != nil {
                SelectionModelView(session: session, projections: projections, transparentBackground: true)
                    .opacity(editing.replacingPresentedPreview ? 0.35 : 1)
            }
            if editing.replacingPresentedPreview {
                ViewThatFits(in: .horizontal) {
                    VStack(spacing: Appearance.grid) {
                        ProgressView().controlSize(.small)
                        Text("Updating preview…").font(Appearance.note).fixedSize()
                    }
                    ProgressView().controlSize(.small)
                }.padding(8).background(Appearance.paper.opacity(0.9)).accessibilityLabel("Updating preview")
            } else if projections.running {
                ProgressView().controlSize(.small).accessibilityLabel("Preparing selected model")
            } else if projections.failure != nil || projections.model == nil {
                Text(projections.failure ?? projections.status).font(Appearance.note).foregroundStyle(projections.failure == nil ? Appearance.ink : Color.red)
                    .fixedSize(horizontal: false, vertical: true).padding(8).background(Appearance.paper.opacity(0.9))
            }
        }.frame(width: modelSize.width, height: modelSize.height)
            .modifier(HUDSurface()).accessibilityLabel("Selected object model")
            .workspaceToolFrame("overlay.selection.model")
            .hoverHint(
                editing.replacingPresentedPreview
                    ? "Updating preview\nThe previous result is still being replaced. Wait for the current result before applying." : projections.status
            )
            .overlay(alignment: .topTrailing) {
                PixelActionGroup {
                    ForEach(InspectorPage.available(in: session, editing: editing).filter { $0 != .model && !$0.isOperation }, id: \.self) { page in
                        let selected = session.selectionInspectorPage == page
                        IconActionButton(
                            page.symbol, title: page.title, detail: selected ? "Click again to close these details." : page.detail,
                            enabled: session.canChangeEditorMode, selected: selected
                        ) { session.openSelectionInspector(page) }
                    }
                    ProjectionControls(projections: projections, session: session, panelWidth: modelSize.width, allowsExpansion: false, compact: true)
                }.fixedSize().workspaceToolFrame("preview").padding(.vertical, Appearance.grid)
            }
            .overlay(alignment: .bottomLeading) {
                if let identity = session.selectionIdentity {
                    let entity = editing.preview?.displayedEntity ?? session.scenePlayer.selectedEntity ?? editing.selectedEntity
                    let instance = InspectedInstance(in: session)
                    ObjectIdentityHeader(
                        identity: identity, compact: true,
                        identifier: entity?.referenceIdentifier ?? (editing.selection?.volume == 1 ? editing.inspectionState?.name : nil),
                        materials: editing.exportMaterials, entity: entity,
                        activate: instance.map { target in { frame in session.activateInstance(target, frame: frame) } },
                        unavailable: instance?.unavailable ?? (instance == nil ? "This preview has no placed instance." : nil)
                    ).foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 1, y: 1)
                        .padding(Appearance.panelPadding).workspaceToolFrame("overlay.selection.identity")
                }
            }
            .allowsHitTesting(!session.isFlying)
            .environment(\.pixelOverlayControls, true).environment(\.workspaceToolFrameScope, "overlay.selection.controls.")
            .onAppear { projections.mode = .model }
    }
}

struct WorkspaceSelectionDetails: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    let maximumSize: CGSize

    private var width: CGFloat {
        let preferred: CGFloat
        switch session.selectionInspectorPage {
        case .textures: preferred = 800
        case .analysis: preferred = 640
        default: preferred = Appearance.panelWidth
        }
        return min(preferred, maximumSize.width)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Appearance.grid) {
                Text(session.selectionInspectorPage.title).font(Appearance.note).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                IconActionButton(
                    "xmark", title: "Close selection details · Esc", detail: "Close these details and keep the selected tool and object."
                ) { session.closeSelectionInspector() }
            }.padding(Appearance.panelPadding)
            WorkspaceInspector(
                session: session, editing: editing, height: max(1, maximumSize.height - 44), showsDocumentContext: false,
                externalModel: true, selectionOverlay: true, selectionDetailsOnly: true, contentWidth: max(1, width - 2 * Appearance.panelPadding))
        }.frame(width: width).fixedSize(horizontal: false, vertical: true)
            .background(Appearance.paper).border(Appearance.muted).contentShape(Rectangle())
            .workspaceToolFrame("overlay.selection.details")
            .environment(\.pixelOverlayControls, false)
    }
}
