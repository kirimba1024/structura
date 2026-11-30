import Analysis
import Assets
import Document
import Editing
import PixelUI
import SwiftUI
import WorldModel

@MainActor struct WorkspaceSelectionLayout {
    static let hudWidth: CGFloat = 160
    let model: CGRect

    init(size: CGSize, rightInset: CGFloat, compactGroup: Bool = false) {
        let right = max(8, size.width - rightInset - 8)
        let available = right - Self.hudWidth - 24
        let width = min(240, max(36, max(min(164, available), available - 720)))
        model = CGRect(x: right - Self.hudWidth - 8 - width, y: 8, width: width, height: compactGroup ? 44 : min(180, max(96, width * 0.85)))
    }
}

struct WorkspaceSelectionOverlay: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Bindable var projections: ProjectionSession
    let modelSize: CGSize

    static func hasSelection(in session: DocumentSession, editing: EditingSession) -> Bool {
        if editing.isStamping || editing.preview?.isPlacement == true && editing.preview?.placement?.source == nil { return false }
        return editing.selectedGroup != nil || editing.selectionRequest != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil
    }

    var body: some View {
        Group {
            if editing.selectedGroup != nil {
                HStack(spacing: Appearance.grid) {
                    identity
                    IconActionButton(
                        CommandIcon.info.symbol, title: InspectorPage.info.title, detail: InspectorPage.info.detail, enabled: session.canChangeEditorMode,
                        selected: session.selectionInspectorPage == .info
                    ) {
                        session.openSelectionInspector(.info)
                    }
                }.padding(Appearance.grid).frame(width: modelSize.width, height: modelSize.height).modifier(HUDSurface())
                    .workspaceToolFrame("overlay.selection.model")
            } else {
                model
            }
        }.allowsHitTesting(!session.isFlying)
            .environment(\.pixelOverlayControls, true).environment(\.workspaceToolFrameScope, "overlay.selection.controls.")
    }

    private var updatingModel: Bool {
        guard editing.replacingPresentedPreview else { return false }
        return editing.preview?.displayedEntity.map { !projections.hasReadyModel(for: $0) } ?? true
    }

    private var model: some View {
        ZStack {
            if projections.model != nil {
                SelectionModelView(session: session, presentation: projections.presentation, transparentBackground: true)
                    .opacity(updatingModel ? 0.35 : 1)
            }
            if updatingModel {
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
                updatingModel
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
                    ModelControls(presentation: projections.presentation)
                }.fixedSize().workspaceToolFrame("preview").padding(.vertical, Appearance.grid)
            }
            .overlay(alignment: .bottomLeading) {
                identity.foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 1, y: 1)
                    .padding(Appearance.panelPadding).workspaceToolFrame("overlay.selection.identity")
            }
            .onAppear { projections.mode = .model }
    }
    @ViewBuilder private var identity: some View {
        if let identity = session.selectionIdentity {
            let entity = editing.preview?.displayedEntity ?? session.scenePlayer.selectedEntity ?? editing.selectedEntity
            let target = SelectionInspectorTarget(editing: editing, player: session.scenePlayer.selected?.id)
            ObjectIdentityHeader(
                identity: identity, compact: true,
                identifier: entity?.referenceIdentifier ?? (editing.selection?.volume == 1 ? editing.inspectionState?.name : nil),
                materials: editing.exportMaterials, entity: entity,
                activate: { frame in session.activateSelectionInformation(target, frame: frame) },
                activationDetail: "Click to read this selection’s current data. Double-click to frame it.")
        }
    }
}

struct WorkspaceSelectionDetails: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    let viewport: CGSize
    @Binding var origin: CGPoint?
    @State private var choosingWiki = false

    private var wikiResources: [WikiSchema.Resource] {
        if session.scenePlayer.selected != nil {
            return SelectionInstanceInformation.wikiResource(nil, player: true).map { [$0] } ?? []
        }
        if let entity = editing.selectedEntity {
            return SelectionInstanceInformation.wikiResource(entity.data, entity: true).map { [$0] } ?? []
        }
        if editing.selectedGroup != nil { return [] }
        if editing.virtualStructure != nil || (editing.selection?.volume ?? 0) > 1 {
            let composition = editing.currentAnalysis?.composition ?? editing.currentSelectionComposition?.value
            return (composition?.materials ?? []).map { .init(resourceID: $0.id, kind: .block) }
        }
        return SelectionInstanceInformation.wikiResource(nil, state: editing.inspectionState).map { [$0] } ?? []
    }

    private var preferredWidth: CGFloat {
        switch session.selectionInspectorPage {
        case .textures: 800
        case .info:
            editing.selectedEntity == nil && editing.selectedGroup == nil && session.scenePlayer.selected == nil
                && (editing.virtualStructure != nil || (editing.selection?.volume ?? 0) > 1) ? 640 : Appearance.panelWidth
        default: Appearance.panelWidth
        }
    }

    var body: some View {
        WorkspaceFloatingPanel(
            title: session.selectionInspectorPage.title, frameName: "overlay.selection.details", viewport: viewport,
            preferredWidth: preferredWidth, origin: $origin
        ) {
            if session.selectionInspectorPage == .info {
                let target = SelectionInspectorTarget(editing: editing, player: session.scenePlayer.selected?.id)
                let resources = wikiResources
                IconActionButton(
                    CommandIcon.wiki.symbol, title: "Read Wiki", detail: "Open an article for the selected object or one of its materials.",
                    disabledReason: session.wikiUnavailable ?? (resources.isEmpty ? "No resource article is available for this selection." : nil)
                ) {
                    guard stillSelected(target) else { return }
                    if resources.count == 1, let resource = resources.first { session.openWiki(resource) }
                    if resources.count > 1 { choosingWiki.toggle() }
                }.hintPopover(isPresented: $choosingWiki) {
                    PagedRows(count: resources.count, pageSize: 8, subject: "materials") { index in
                        let resource = resources[index]
                        TextActionButton(ObjectNames.display(resource.resourceID), detail: "Open this material’s Wiki article.", expands: true) {
                            guard stillSelected(target) else { return }
                            choosingWiki = false
                            session.openWiki(resource)
                        }
                    }.padding(Appearance.panelPadding).frame(width: 248).background(Appearance.paper)
                }
                IconActionButton(
                    "gearshape", title: "Properties…", detail: "Open the data editor for this selection.",
                    disabledReason: WorkspaceCommand.editData.disabledReason(in: session)
                ) {
                    guard stillSelected(target) else { return }
                    WorkspaceCommand.editData.perform(in: session)
                }
            }
            IconActionButton(
                CommandIcon.cancel.symbol, title: "Close selection details · Esc", detail: "Close these details and keep the selected tool and object."
            ) { session.closeSelectionInspector() }
        } content: { size in
            WorkspaceInspector(
                session: session, editing: editing, height: size.height, showsDocumentContext: false,
                externalModel: true, selectionOverlay: true, selectionDetailsOnly: true, contentWidth: max(1, size.width - 2 * Appearance.panelPadding))
        }.environment(\.pixelOverlayControls, false)
    }

    private func stillSelected(_ target: SelectionInspectorTarget) -> Bool {
        session.editing === editing && session.selectionInspectorPage == .info
            && target == SelectionInspectorTarget(editing: editing, player: session.scenePlayer.selected?.id)
    }
}
