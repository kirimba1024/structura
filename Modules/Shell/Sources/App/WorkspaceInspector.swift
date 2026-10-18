import Editing
import Document
import DataUI
import PixelUI
import Voxel
import Meshing
import MapsCore
import SwiftUI
import Minecraft
import WorldModel

struct WorkspaceInspector: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession
    let height: CGFloat
    @State private var tab = "Info"
    @State private var brushSettingsShown = false

    init(session: DocumentSession,editing: EditingSession,height: CGFloat) {
        self.session = session; self.editing = editing; placing = editing.placement; self.height = height
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                VStack(alignment: .leading,spacing: 0) {
                    Text(editing.preview?.isPlacement == true ? editing.placementName : editing.brushModel.pointerTool == .select ? session.scenePlayer.selected?.name ?? (editing.selection == nil && editing.virtualStructure == nil ? "Editor" : editing.selectionName) : editing.brushModel.pointerTool == .paint && editing.structure != nil ? "Build" : editing.brushModel.pointerTool.rawValue).font(Appearance.body).lineLimit(1).help(editing.selectionName)
                }
                Spacer(minLength: 0)
                if let entity = editing.selectedEntity,EntityEquipmentEditing.supports(entity.data) {
                    Button("Gear") { session.openDataEditor(entities: true,tab: .inventory) }
                        .disabled(!WorkspaceCommand.editEntities.enabled(in: session)).help("Edit held weapons and armor")
                }
                if let entry = editing.exportMaterials?.guide?.entry(editing.selectedEntity?.referenceIdentifier ?? editing.selectionModel.selectionState?.name ?? "") {
                    ResourceInfoButton(entry: entry)
                } else if editing.selectedEntity == nil,(editing.selection?.volume ?? 0) > 1 {
                    SelectionCompositionButton(editing: editing)
                }
                Button { session.clearSelection() } label: { Image(systemName: "xmark") }
                    .frame(width: 28).help("Clear selection").disabled(session.scenePlayer.selected == nil && editing.selection == nil && editing.virtualStructure == nil || editing.busy)
            }.padding(.horizontal,8).frame(height: 36)
            HStack(spacing: 4) {
                ApplyModeToggle(editing: editing).toggleStyle(.checkbox).font(Appearance.note)
                Spacer(minLength: 0)
                if session.canOrbitScene {
                    Button("Fit") { session.frameSelection() }.help("Find a clear view of the selection · F")
                    Button("−") { session.zoomStructure(factor: 1.25) }.accessibilityLabel("Zoom out")
                    Button("+") { session.zoomStructure(factor: 0.8) }.accessibilityLabel("Zoom in")
                }
            }.frame(height: 28).padding(.horizontal,8).padding(.bottom,4)
            PointerTools(editing: editing,includesWholeStructure: session.scenePlayer.selected == nil,session: session,includesApplyMode: false).buttons
                .padding(.horizontal,8).padding(.bottom,4)
            if session.paintCatalogShown || editing.brushModel.pointerTool == .paint {
                paintPanel
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        if let region = editing.selectionModel.region,let a = region.selected.a {
                            Button("Back to selection · \(BlockSelection(a,region.selected.b ?? a).description)") { _ = editing.focusRegion() }.font(Appearance.note)
                        }
                        if editing.preview?.isPlacement == true || editing.isStamping {
                            ActionBar(editing: editing).placement
                        } else if editing.brushModel.pointerTool == .erase {
                            PointerTools(editing: editing,session: session,includesApplyMode: false,showsToolButtons: false)
                        } else if let player = session.scenePlayer.selected {
                            ProjectionPanel(projections: editing.projections,session: session,previewHeight: previewHeight,compact: true)
                            Text(player.name).font(Appearance.body)
                            Button("Inventory") { session.editSelectedPlayer(tab: .inventory) }
                            EntityTransformPanel(session: session)
                            Button("Edit player data") { session.editSelectedPlayer() }
                        } else if editing.selection != nil || editing.virtualStructure != nil {
                            if editing.selectedEntity == nil,editing.virtualStructure == nil {
                                SelectionBoundsPanel(editing: editing,pick: { session.startSelecting() },compact: true)
                            } else { selectionCoordinates }
                            SelectionActions(editing: editing,session: session)
                            HStack(spacing: 4) {
                                ForEach(["Info","Transform","Operations"],id: \.self) { value in
                                    Button(value) { tab = value }.buttonStyle(PixelButtonStyle(expands: true,selected: tab == value))
                                }
                            }.font(Appearance.note)
                            if tab == "Info",editing.selectedEntity == nil,(editing.selection?.volume ?? 0) > 1 {
                                SelectionCompositionPanel(projections: editing.projections,materials: editing.exportMaterials)
                            }
                            if tab != "Operations" {
                                ProjectionPanel(projections: editing.projections,session: session,previewHeight: previewHeight,compact: true)
                            }
                            if tab == "Info" {
                                if let entry = editing.exportMaterials?.guide?.entry(editing.selectedEntity?.referenceIdentifier ?? editing.selectionModel.selectionState?.name ?? "") {
                                    ResourceGuideCard(entry: entry)
                                }
                                SelectionInformationPanel(editing: editing)
                            } else if tab == "Transform" {
                                if editing.selectedEntity != nil { EntityTransformPanel(session: session) }
                                else if editing.virtualStructure == nil { BlockRotationPanel(editing: editing) }
                            } else if editing.selectedEntity == nil,editing.virtualStructure == nil {
                                SelectionEditor(editing: editing,session: session,includesBounds: false)
                                ClipboardPanel(editing: editing,showsActions: false)
                            }
                        } else {
                            Text("Select a block or entity to inspect it").font(Appearance.note)
                            if editing.structure != nil { Button("Select whole structure") { editing.selectDocument() } }
                            ClipboardPanel(editing: editing)
                            if session.cursorMode,!session.inspection.name.isEmpty {
                                CursorInspectionPanel(session: session,inspection: session.inspection,preview: session.inspection.preview)
                            }
                        }
                    }.padding(.horizontal,8).padding(.vertical,4)
                }.frame(maxHeight: .infinity).clipped()
            }

        }.frame(width: Appearance.panelWidth,height: height).clipped().background(Appearance.paper)
            .overlay(alignment: .trailing) { Rectangle().fill(Appearance.muted).frame(width: 1) }
    }

    private var paintPanel: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text(editing.preview?.isPlacement == true || editing.isStamping ? editing.placementName : ObjectNames.display(editing.materialModel.blockIdentifier))
                    .font(Appearance.note).lineLimit(1).frame(maxWidth: .infinity,alignment: .leading)
                Button { brushSettingsShown.toggle() } label: { Image(systemName: "slider.horizontal.3") }.help("Brush and placement settings")
                    .popover(isPresented: $brushSettingsShown) {
                        ScrollView {
                            if editing.preview?.isPlacement == true || editing.isStamping { ActionBar(editing: editing).placement.padding(8) }
                            else { PointerTools(editing: editing,session: session,includesApplyMode: false,showsToolButtons: false).padding(8) }
                        }.frame(width: 320,height: 400).background(Appearance.paper)
                    }
            }.padding(.horizontal,8)
            HStack(spacing: 4) {
                Button("Place") { editing.brushModel.placeBlocks = true }.buttonStyle(PixelButtonStyle(expands: true,selected: editing.brushModel.placeBlocks))
                Button("Replace") { editing.brushModel.placeBlocks = false }.buttonStyle(PixelButtonStyle(expands: true,selected: !editing.brushModel.placeBlocks))
                Stepper("Size \(editing.brushModel.brushSize)",value: $editing[dynamicMember: \.brushModel.brushSize],in: 1...17).font(Appearance.note)
            }.padding(.horizontal,8).disabled(editing.preview != nil || editing.isStamping || editing.brushModel.strokeActive || editing.busy)
            if session.canOrbitScene {
                Stepper("Build plane Y: \(editing.buildPlaneY ?? 0)",value: Binding(get: { editing.buildPlaneY ?? 0 },set: { editing.brushModel.planeY = $0 }),in: editing.height.minimum...editing.height.maximum-1)
                    .font(Appearance.note).padding(.horizontal,8).disabled(editing.preview != nil || editing.isStamping || editing.brushModel.strokeActive || editing.busy)
            }
            Text(editing.preview != nil ? "Apply to place · Esc cancels" : editing.isStamping || editing.brushModel.applyImmediately ? "Click to place · Undo reverses" : "Click to preview · Apply to place")
                .font(Appearance.note).lineLimit(1).padding(.horizontal,8).frame(maxWidth: .infinity,alignment: .leading)
            ScenePalette(session: session,embedded: true).frame(maxWidth: .infinity,maxHeight: .infinity)
        }
    }

    private var previewHeight: CGFloat { min(160,max(80,height-540-((editing.selection?.volume ?? 0) > 1 && editing.selectedEntity == nil ? 32 : 0))) }

    private var selectionCoordinates: some View {
        VStack(alignment: .leading,spacing: 4) {
            if let virtual = editing.virtualStructure {
                Text("Virtual structure · \(virtual.value.size.x) × \(virtual.value.size.y) × \(virtual.value.size.z)")
                if let origin = virtual.origin { PositionCoordinates(position: origin.vector,integral: true,label: "Source") }
                Text("Copy to transfer this structure, or Duplicate to place copies with a cursor preview.")
            } else if let entity = editing.selectedEntity {
                PositionCoordinates(position: entity.position)
            } else if let selection = editing.selection {
                if selection.volume == 1 {
                    PositionCoordinates(position: selection.lower.vector,integral: true)
                } else {
                    let center = (selection.lower.vector+selection.upper.vector+SIMD3(repeating: 1))/2
                    Text(selection.description)
                    PositionCoordinates(position: center,label: "Center")
                    PositionCoordinates(position: selection.lower.vector,integral: true,label: "From")
                    PositionCoordinates(position: selection.upper.vector,integral: true,label: "To")
                }
            }
        }.font(Appearance.note).monospacedDigit().textSelection(.enabled).frame(maxWidth: .infinity,alignment: .leading)
    }

}

struct SelectionActions: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession

    var body: some View {
        VStack(spacing: 4) {
            if editing.regionRequest != nil {
                HStack(spacing: 4) {
                    Button(editing.isolation == nil ? "Isolate" : "Show world") { session.isolateSelection() }
                    Button("Edit copy") { session.workshop.editSelected() }.disabled(session.isWorkshop)
                }
            }
            if editing.virtualStructure == nil {
                HStack(spacing: 4) {
                    Button("Properties") { session.openDataEditor() }
                        .disabled(!WorkspaceCommand.editData.enabled(in: session))
                    if let object = editing.selectionModel.selectionObject,InventoryEditing.containsInventory(object) {
                        Button("Inventory") { session.openDataEditor(tab: .inventory) }
                            .disabled(!WorkspaceCommand.editData.enabled(in: session))
                    } else if let state = editing.selectionModel.selectionState,ContainerSchema.isBlock(identifier: state.name) {
                        Button("Inventory") { session.openDataEditor(tab: .inventory) }
                            .disabled(!WorkspaceCommand.editData.enabled(in: session))
                    }
                }
            }
            HStack(spacing: 4) {
                Button {
                    if editing.selectedEntity != nil { session.entityTransform.activate(.move,in: session) }
                    else { editing.copy(.move) }
                } label: { Text("Move") }.disabled(editing.virtualStructure != nil)
                Button("Duplicate") { editing.copy(.stamp) }
                    .frame(width: 118)
                    .help("Place copies with the cursor. Esc finishes placement.")
                Button("Delete") { editing.deleteSelection() }.disabled(editing.preview != nil)
            }
            HStack(spacing: 4) {
                Button { editing.copy(.copy) } label: { ToolLabel("Copy",.copy) }
                Button { editing.paste(followCursor: true) } label: { ToolLabel("Paste",.paste) }.disabled(editing.clipboard == nil)
                Menu("More") {
                    Button("Frame selection") { session.frameSelection() }
                    Button("Inspect all sides…") { session.openTools(.structure) }
                    Button("Edit copy…") { session.workshop.editSelected() }.disabled(session.isWorkshop || editing.regionRequest == nil && editing.virtualStructure == nil)
                    Button("Edit NBT…") { WorkspaceCommand.editData.perform(in: session) }.disabled(!WorkspaceCommand.editData.enabled(in: session))
                    Divider()
                    Button("Export structure…") { editing.exportSelection() }
                    Button("Export 3D model…") { editing.exportModel() }
                }
            }
        }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.fileBusy || editing.selection == nil && editing.virtualStructure == nil || editing.preview != nil)
    }
}
