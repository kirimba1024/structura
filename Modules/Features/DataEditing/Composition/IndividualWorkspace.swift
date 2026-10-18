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
                Button("Browse") { catalogShown.toggle() }.buttonStyle(PixelButtonStyle(selected: catalogShown))
                    .hoverHint("Browse individuals\nChoose a block, entity, item or saved player. Pending input stays with its original object.")
                Spacer(minLength: 0)
                Button("Edit") { catalogShown = false; individual.editorTab = .properties; individual.editorShown = true }.disabled(!individual.hasContent)
                    .hoverHint("Edit properties\nOpen this object's properties, inventory and complete NBT data. Accepting changes uses the actions at the bottom of the form.")
                if individual.editorShown {
                    Button { individual.editorShown = false } label: { Image(systemName: "xmark") }
                        .hoverHint("Back to preview\nClose the fields and show the model. Pending input stays with this object.").accessibilityLabel("Back to preview")
                }
            }.padding(8).frame(height: 48)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            if !catalogShown,let identity = individual.identity(in: session) {
                ObjectIdentityHeader(identity: identity,source: individual.context?.source(in: session) ?? individual.source)
            }
            VStack(spacing: 0) {
                if catalogShown || !individual.hasContent {
                    IndividualCatalog(session: session,individual: individual,players: session.players)
                } else if individual.editorShown {
                    if let context = individual.context,individual.isLive(in: session) {
                        DataWorkspace(session: session,editing: editing,players: session.players,context: context,embedded: true,tab: $individual.editorTab).id(context.id).disabled(individual.busy)
                    } else if let draft = individual.draft {
                        IndividualTemplatePanel(draft: draft,individual: individual,session: session,editing: editing,tab: $individual.editorTab).id(draft.id)
                    }
                } else {
                    individualDetail.frame(maxWidth: .infinity,maxHeight: .infinity)
                }
            }.frame(maxWidth: .infinity,maxHeight: .infinity)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ScrollView {
                Text(individual.message).font(Appearance.note).fixedSize(horizontal: false,vertical: true).frame(maxWidth: .infinity,alignment: .leading)
            }.padding(8).frame(height: 44)
        }.background(Appearance.paper).onAppear { editing.projections.rotationPaused = true }
            .onChange(of: individual.identifier) { _,_ in catalogShown = false }
            .onChange(of: individual.context?.id) { _,_ in catalogShown = false }
            .onChange(of: individual.draft?.id) { _,_ in catalogShown = false }
    }

    private var individualDetail: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading,spacing: 8) {
                    identityDetails.padding(.horizontal,8)
                    if individual.kind == .player,individual.isLive(in: session) {
                        PanelNote(individual.playerPreviewStatus(in: session)).padding(.horizontal,8).frame(height: 28)
                    }
                    ProjectionPanel(projections: editing.projections,session: session,allowsExpansion: false)
                    if individual.isLive(in: session),individual.kind == .block { IndividualLiveBlockPanel(editing: editing) }
                    if let draft = individual.draft,draft.value.kind == .block {
                        VStack(alignment: .leading,spacing: 8) {
                            Text("Block states").font(Appearance.body)
                            IndividualBlockStateForm(state: Binding(get: { draft.value.state },set: { draft.value.state = $0 }),guide: editing.exportMaterials?.guide)
                        }.padding(8).disabled(individual.busy || editing.preview != nil)
                    }
                    if let entry = editing.exportMaterials?.guide?.entry(individual.identifier) { ResourceGuideCard(entry: entry,showsSummary: false).padding(8) }
                }
            }.frame(maxHeight: .infinity)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            individualActions
        }.frame(width: Appearance.panelWidth)
    }

    private var individualActions: some View {
            VStack(spacing: 4) {
                if individual.isLive(in: session),individual.kind != .player {
                    if individual.kind == .block { Button("Use block") { individual.useSelectedBlock(in: session) }.hoverHint("Use this block for painting\nChoose this block and its states as the paint material. This does not change the selected block.") }
                    if individual.canEditCopy(in: session) { Button("Edit a copy") { individual.editCopy(in: session) }.hoverHint("Edit a copy\nCreate an independent template with this object's current data. Placing the template adds a copy to the destination document.") }
                } else if individual.draft != nil {
                    Button(editing.structure == nil ? "Place in world" : "Place in structure") { individual.place(in: session) }
                        .disabled(!individual.canPlace(in: session))
                        .hoverHint("Place a copy\nValidate the template and its pending fields, return to the scene and choose a position with the cursor. Undo reverses placement.")
                    if editing.structure == nil {
                        if session.applicationRoot.workshop.editor == nil {
                            Button("New structure") { session.applicationRoot.workshop.createEmpty() }
                                .disabled(session.applicationRoot.workshop.busy)
                                .hoverHint("New structure\nOpen an empty structure for direct building. This template stays available in Individual.")
                        } else {
                            Button("Place in structure") { individual.place(in: session,target: .structure) }
                                .disabled(!individual.canPlace(in: session,target: .structure))
                                .hoverHint("Place in structure\nSwitch to the open structure and place a copy of this template there.")
                        }
                    } else if session !== session.applicationRoot,let parent = session.applicationRoot.editing,parent.structure == nil {
                        Button("Place in world") { individual.place(in: session,target: .world) }
                            .disabled(!individual.canPlace(in: session,target: .world))
                            .hoverHint("Place in world\nReturn to the parent world and place a copy of this template there. The structure keeps its own history.")
                    }
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).padding(8).frame(height: 76,alignment: .top)
                .disabled(individual.busy || editing.busy || editing.fileBusy || editing.preview != nil)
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
