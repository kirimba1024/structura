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
                }
                Button { session.clearSelection() } label: { Image(systemName: "xmark") }
                    .frame(width: 28).help("Clear selection").disabled(session.scenePlayer.selected == nil && editing.selection == nil && editing.virtualStructure == nil || editing.busy)
            }.padding(.horizontal,8).frame(height: 36)
            HStack(spacing: 4) {
                ApplyModeToggle(editing: editing).toggleStyle(.checkbox).font(Appearance.note)
                Spacer(minLength: 0)
                Button { session.openPalette() } label: {
                    HStack(spacing: 4) { Image(systemName: "square.grid.3x3"); Text("Palette"); Text("B").font(Appearance.note) }
                }.disabled(!session.canChoosePalette)
                    .popover(isPresented: $session.paletteShown,arrowEdge: .trailing) { ScenePalette(session: session) }
            }.frame(height: 28).padding(.horizontal,8).padding(.bottom,4)
            if session.canOrbitScene {
                VStack(alignment: .leading,spacing: 4) {
                    HStack(spacing: 4) {
                        Button("Fit") { session.frameSelection() }.help("Fit the selection or the whole structure in view · F")
                        Button("−") { session.zoomStructure(factor: 1.25) }.accessibilityLabel("Zoom out")
                        Button("+") { session.zoomStructure(factor: 0.8) }.accessibilityLabel("Zoom in")
                    }.buttonStyle(PixelButtonStyle(expands: true))
                    PanelNote("Right-drag to orbit · Scroll to zoom")
                }.padding(.horizontal,8).frame(height: structureControlsHeight)
            }
            ScrollView {
                VStack(spacing: 0) {
                    if let region = editing.selectionModel.region,let a = region.selected.a {
                        Button("Back to selection · \(BlockSelection(a,region.selected.b ?? a).description)") { _ = editing.focusRegion() }
                            .font(Appearance.note).padding(.horizontal,8).padding(.bottom,4)
                    }
                    PointerTools(editing: editing,includesWholeStructure: session.scenePlayer.selected == nil,session: session,includesApplyMode: false).padding(.horizontal,8).padding(.bottom,4)
                    if editing.preview?.isPlacement == true || editing.isStamping {
                        ActionBar(editing: editing).placement.padding(8)
                    } else if editing.brushModel.pointerTool == .select,let player = session.scenePlayer.selected {
                        ProjectionPanel(projections: editing.projections,session: session,previewHeight: previewHeight,compact: true)
                        VStack(alignment: .leading,spacing: 8) {
                            Text("Saved player").font(Appearance.note)
                            if let position = player.position { PositionCoordinates(position: position) }
                            HStack(spacing: 4) {
                                Button("Inventory") { session.editSelectedPlayer(tab: .inventory) }
                                Button("Ender chest") { session.editSelectedPlayer(tab: .inventory,inventoryKey: "EnderItems") }
                            }.buttonStyle(PixelButtonStyle(expands: true))
                            EntityTransformPanel(session: session)
                            Button("Edit player data") { session.editSelectedPlayer() }
                        }.padding(8)
                    } else if editing.brushModel.pointerTool == .select,editing.selection != nil || editing.virtualStructure != nil {
                        if editing.selectedEntity == nil,editing.virtualStructure == nil {
                            SelectionBoundsPanel(editing: editing,pick: { session.startSelecting() },compact: true).padding(.horizontal,8).padding(.vertical,4)
                        } else if editing.virtualStructure != nil { selectionCoordinates.padding(.horizontal,8).padding(.bottom,4) }
                        SelectionActions(editing: editing,session: session).padding(.horizontal,8).padding(.vertical,4)
                        if editing.preview?.isPlacement == true || editing.isStamping {
                            ActionBar(editing: editing).placement.padding(8)
                        } else {
                            ProjectionPanel(projections: editing.projections,session: session,previewHeight: previewHeight,compact: true)
                        }
                        if editing.selectedEntity != nil { EntityTransformPanel(session: session) }
                        else if editing.virtualStructure == nil { BlockRotationPanel(editing: editing) }
                        if editing.virtualStructure == nil {
                            DisclosureGroup("Properties and data") { SelectionInformationPanel(editing: editing) }
                                .padding(.horizontal,8).padding(.vertical,4)
                        }
                        if editing.selectedEntity == nil,editing.virtualStructure == nil {
                            DisclosureGroup("Selection operations") {
                                SelectionEditor(editing: editing,session: session,includesBounds: false)
                            }.padding(.horizontal,8).padding(.vertical,4)
                            if editing.clipboard != nil { ClipboardPanel(editing: editing,showsActions: false).padding(.horizontal,8).padding(.vertical,4) }
                        }
                    } else if editing.brushModel.pointerTool == .select {
                        Text("Select a block or entity to inspect it").font(Appearance.note).padding(8)
                    }
                    if editing.brushModel.pointerTool == .select,session.scenePlayer.selected == nil,editing.selection == nil && editing.virtualStructure == nil { ClipboardPanel(editing: editing).padding(8) }
                    if editing.brushModel.pointerTool == .select,editing.selection == nil,editing.virtualStructure == nil,session.cursorMode,!session.inspection.name.isEmpty,session.scenePlayer.selected == nil || !MapMarkerLayout.same(session.inspection.entity,session.scenePlayer.entity) {
                        CursorInspectionPanel(session: session,inspection: session.inspection,preview: session.inspection.preview)
                    }
                }
            }.frame(height: max(1,height-68-structureControlsHeight)).clipped()
        }.frame(width: Appearance.panelWidth).background(Appearance.paper)
            .overlay(alignment: .trailing) { Rectangle().fill(Appearance.muted).frame(width: 1) }
    }

    private var structureControlsHeight: CGFloat { session.canOrbitScene ? 52 : 0 }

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
