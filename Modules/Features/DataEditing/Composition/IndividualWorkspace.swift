import Editing
import DataUI
import PixelUI
import Voxel
import Meshing
import MapsCore
import SwiftUI

struct IndividualWorkspace: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Bindable var individual: IndividualSession
    @State private var catalogShown = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                IconActionButton("arrow.left",title: "Back to scene · Esc",detail: "Return to the main scene. The current template and pending input are kept.") { session.closeTools() }.frame(width: 28)
                IconActionButton("square.grid.2x2",title: "Browse individuals",detail: "Choose a block, entity, item or saved player. Pending input stays with its original object.",selected: catalogShown) { catalogShown.toggle() }.frame(width: Appearance.controlHeight)
                if individual.draft != nil {
                    IconActionButton("trash",title: "Discard template",detail: "Discard this template and its pending fields. Placed objects stay in their destination document.",enabled: !individual.busy) { individual.discardTemplate(in: session) }.frame(width: Appearance.controlHeight)
                }
                Text(individual.message).font(Appearance.note).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity,alignment: .leading).frame(height: Appearance.controlHeight)
                    .hoverHint(individual.message).textSelection(.enabled)
                IconActionButton("slider.horizontal.3",title: "Edit properties",detail: "Open this object's properties, inventory and complete NBT data. Accepting changes uses the actions at the bottom of the form.",selected: individual.editorShown,disabledReason: individual.hasContent ? nil : "Choose an object from the catalog or select one in the scene") { catalogShown = false; individual.editorTab = .properties; individual.editorShown = true }.frame(width: Appearance.controlHeight)
                if individual.editorShown {
                    Button { individual.editorShown = false } label: { Image(systemName: "xmark") }
                        .hoverHint("Back to preview\nClose the fields and show the model. Pending input stays with this object.").accessibilityLabel("Back to preview")
                }
            }.padding(8).frame(height: 48)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            if !catalogShown,let identity = individual.identity(in: session) {
                ObjectIdentityHeader(identity: identity,source: individual.context?.source(in: session) ?? individual.source,
                    identifier: individual.identifier,materials: editing.exportMaterials,entity: editing.selectedEntity ?? session.scenePlayer.selectedEntity,
                    activate: individual.instance.map { target in { frame in session.activateInstance(target,frame: frame) } },
                    unavailable: individual.instance?.unavailable ?? (individual.instance == nil ? "A catalog template has no placed instance." : nil))
            }
            VStack(spacing: 0) {
                if catalogShown || !individual.hasContent {
                    IndividualCatalog(session: session,individual: individual,players: session.players)
                } else if individual.editorShown {
                    GeometryReader { geometry in
                        HStack(spacing: 0) {
                            if geometry.size.width >= Appearance.panelWidth*2 {
                                ProjectionPanel(projections: editing.projections,session: session,panelWidth: geometry.size.width/2,previewHeight: max(1,geometry.size.height-ProjectionPanel.height+ProjectionPanel.defaultPreviewHeight),allowsExpansion: false)
                            }
                            individualEditor.frame(maxWidth: .infinity,maxHeight: .infinity)
                        }
                    }
                } else {
                    individualDetail.frame(maxWidth: .infinity,maxHeight: .infinity)
                }
            }.frame(maxWidth: .infinity,maxHeight: .infinity)
            if !catalogShown,let draft = individual.draft {
                Rectangle().fill(Appearance.muted).frame(height: 1)
                IndividualTemplateActions(session: session,editing: editing,individual: individual,draft: draft)
            }
        }.background(Appearance.paper).onAppear { editing.projections.rotationPaused = true }
            .onChange(of: individual.identifier) { _,_ in catalogShown = false }
            .onChange(of: individual.context?.id) { _,_ in catalogShown = false }
            .onChange(of: individual.draft?.id) { _,_ in catalogShown = false }
    }

    private var individualDetail: some View {
        GeometryReader { geometry in
            if geometry.size.width >= Appearance.panelWidth*2 {
                HStack(spacing: 0) {
                    ProjectionPanel(projections: editing.projections,session: session,panelWidth: geometry.size.width-Appearance.panelWidth,previewHeight: max(1,geometry.size.height-ProjectionPanel.height+ProjectionPanel.defaultPreviewHeight),allowsExpansion: false)
                    VStack(spacing: 0) {
                        ScrollView { individualInformation }
                        if individual.draft == nil { individualActions }
                    }.frame(width: Appearance.panelWidth)
                }
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 0) {
                            ProjectionPanel(projections: editing.projections,session: session,panelWidth: geometry.size.width,allowsExpansion: false)
                            individualInformation
                        }
                    }
                    if individual.draft == nil { individualActions }
                }
            }
        }
    }

    @ViewBuilder private var individualEditor: some View {
        if let context = individual.context,individual.isLive(in: session) {
            DataWorkspace(session: session,editing: editing,players: session.players,context: context,tab: $individual.editorTab).id(context.id)
                .disabled(reason: individual.busy ? "Wait for this object's operation to finish" : nil)
        } else if let draft = individual.draft {
            IndividualTemplatePanel(draft: draft,individual: individual,session: session,editing: editing,tab: $individual.editorTab).id(draft.id)
        }
    }

    private var individualInformation: some View {
        VStack(alignment: .leading,spacing: 8) {
            identityDetails.padding(8)
            if individual.kind == .player,individual.isLive(in: session) {
                PanelNote(individual.playerPreviewStatus(in: session)).padding(.horizontal,8)
            }
            if individual.isLive(in: session),individual.kind == .block { IndividualLiveBlockPanel(editing: editing) }
            if let draft = individual.draft,draft.value.kind == .block {
                VStack(alignment: .leading,spacing: 8) {
                    IndividualBlockStateForm(state: Binding(get: { draft.value.state },set: { draft.value.state = $0 }),guide: editing.exportMaterials?.guide)
                }.padding(8).disabled(reason: individual.busy ? "Wait for this object's operation to finish" : editing.preview != nil ? "Apply or cancel the current preview first" : nil)
            }
            if let entry = editing.exportMaterials?.guide?.entry(individual.identifier) { ResourceGuideCard(entry: entry,showsSummary: false).padding(8) }
        }.frame(maxWidth: .infinity,alignment: .leading)
    }

    private var individualActions: some View {
            HStack(spacing: Appearance.grid) {
                if individual.isLive(in: session),individual.kind != .player {
                    if individual.kind == .block { IconActionButton("eyedropper",title: "Use this block for painting",detail: "Choose this block and its states as the paint material. This does not change the selected block.") { individual.useSelectedBlock(in: session) }.frame(width: Appearance.controlHeight) }
                    if individual.canEditCopy(in: session) { IconActionButton("square.and.pencil",title: "Edit a copy",detail: "Create an independent template with this object's current data. Placing the template adds a copy to the destination document.") { individual.editCopy(in: session) }.frame(width: Appearance.controlHeight) }
                }
                Spacer(minLength: 0)
            }.padding(8).frame(height: Appearance.controlHeight+Appearance.panelPadding*2)
                .disabled(reason: individual.busy || editing.busy || editing.fileBusy ? "Wait for the current edit or file operation to finish" : editing.preview != nil ? "Apply or cancel the current preview first" : nil)
    }

    private var identityDetails: some View {
        VStack(alignment: .leading,spacing: 8) {
            Text(individual.identifier).font(Appearance.note).textSelection(.enabled)
            if individual.isLive(in: session) {
                if individual.kind == .player,let player = session.players.selected,let position = player.position {
                    Text(player.dimension).font(Appearance.note)
                    PositionCoordinates(position: position)
                } else if let entity = editing.selectedEntity { PositionCoordinates(position: entity.position) }
                else if let point = editing.cornerA { PositionCoordinates(position: point.vector,integral: true) }
            } else if let draft = individual.draft { Text(draft.previewStatus).font(Appearance.note).hoverHint("Changes stay in this copy. Update preview shows the edited data; Place creates a copy in the scene.") }
        }.frame(maxWidth: .infinity,alignment: .leading)
    }
}
