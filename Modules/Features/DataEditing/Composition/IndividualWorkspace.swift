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

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Back") { session.closeTools() }.frame(width: 80)
                Text("Individual").font(Appearance.title)
                Spacer(minLength: 8)
                Button("Properties") { individual.editorTab = .properties; individual.editorShown = true }.disabled(!individual.hasContent)
                Button("Advanced") { individual.editorTab = .fields; individual.editorShown = true }.disabled(!individual.hasContent)
                if individual.editorShown {
                    Button { individual.editorShown = false } label: { Image(systemName: "xmark") }
                        .help("Close editor").accessibilityLabel("Close editor")
                }
                Button("Structure (U)") { session.openStructure() }
                if session.hasIndividualSelection {
                    Button("Inspect selection") { individual.inspect(in: session) }
                        .disabled(editing.busy || editing.fileBusy || editing.preview != nil || individual.busy)
                }
            }.padding(8).frame(height: 48)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            HStack(spacing: 0) {
                IndividualCatalog(session: session,individual: individual,players: session.players)
                Rectangle().fill(Appearance.muted).frame(width: 1)
                if individual.editorShown {
                    individualDetail
                    Rectangle().fill(Appearance.muted).frame(width: 1)
                    if let context = individual.context,individual.isLive(in: session) {
                        DataWorkspace(session: session,editing: editing,players: session.players,context: context,embedded: true,tab: $individual.editorTab).id(context.id).disabled(individual.busy)
                    } else if let draft = individual.draft {
                        IndividualTemplatePanel(draft: draft,individual: individual,session: session,editing: editing,tab: $individual.editorTab).id(draft.id)
                    }
                } else {
                    GeometryReader { geometry in
                        VStack(spacing: 0) {
                            ScrollView { identity.padding(8) }.frame(height: 92)
                            ProjectionPanel(projections: editing.projections,session: session,panelWidth: geometry.size.width,
                                            previewHeight: max(1,geometry.size.height-92-76-(ProjectionPanel.height-200)),allowsExpansion: false)
                            individualActions
                        }
                    }
                }
            }.frame(maxWidth: .infinity,maxHeight: .infinity)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ScrollView {
                Text(individual.message).font(Appearance.note).fixedSize(horizontal: false,vertical: true).frame(maxWidth: .infinity,alignment: .leading)
            }.padding(8).frame(height: 44)
        }.background(Appearance.paper)
    }

    private var individualDetail: some View {
        VStack(spacing: 0) {
            ScrollView { identity.padding(8) }.frame(height: 112)
            ScrollView {
                VStack(alignment: .leading,spacing: 8) {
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
                    if let entry = editing.exportMaterials?.guide?.entry(individual.identifier) { ResourceGuideCard(entry: entry).padding(8) }
                    if let draft = individual.draft {
                        PanelNote(draft.value.kind == .item ? "Places a dropped item stack. Components and custom data travel with the copy." : "Places a copy with a cursor preview. Click to choose a position, then Apply. Undo reverses placement.").padding(8)
                    }
                }
            }.frame(maxHeight: .infinity)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            individualActions
        }.frame(width: Appearance.panelWidth)
    }

    private var individualActions: some View {
            VStack(spacing: 4) {
                if individual.isLive(in: session),individual.kind != .player {
                    if individual.kind == .block { Button("Use block") { individual.useSelectedBlock(in: session) } }
                    if individual.canEditCopy(in: session) { Button("Edit a copy") { individual.editCopy(in: session) } }
                } else if individual.draft != nil {
                    Button(editing.structure == nil ? "Place in world" : "Place in structure") { individual.place(in: session) }
                        .disabled(!individual.canPlace(in: session))
                    if editing.structure == nil {
                        if session.applicationRoot.workshop.editor == nil {
                            Button("New structure") { session.applicationRoot.workshop.createEmpty() }
                                .disabled(session.applicationRoot.workshop.busy)
                        } else {
                            Button("Place in structure") { individual.place(in: session,target: .structure) }
                                .disabled(!individual.canPlace(in: session,target: .structure))
                        }
                    } else if session !== session.applicationRoot,let parent = session.applicationRoot.editing,parent.structure == nil {
                        Button("Place in world") { individual.place(in: session,target: .world) }
                            .disabled(!individual.canPlace(in: session,target: .world))
                    }
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).padding(8).frame(height: 76,alignment: .top)
                .disabled(individual.busy || editing.busy || editing.fileBusy || editing.preview != nil)
    }

    private var identity: some View {
        VStack(alignment: .leading,spacing: 8) {
            Text(individual.name).font(Appearance.body).fixedSize(horizontal: false,vertical: true)
            Text(individual.identifier).font(Appearance.note).textSelection(.enabled)
            Text("Source: "+individual.source).font(Appearance.note).fixedSize(horizontal: false,vertical: true).textSelection(.enabled)
            if individual.isLive(in: session) {
                if individual.kind == .player,let player = session.players.selected,let position = player.position {
                    Text(player.dimension).font(Appearance.note)
                    PositionCoordinates(position: position)
                } else if let entity = editing.selectedEntity { PositionCoordinates(position: entity.position) }
                else if let point = editing.cornerA { PositionCoordinates(position: point.vector,integral: true) }
            } else if let draft = individual.draft { Text(draft.previewStatus).font(Appearance.note).help("Changes stay in this copy. Update preview shows the edited data; Place creates a copy in the scene.") }
        }.frame(maxWidth: .infinity,alignment: .leading)
    }
}
