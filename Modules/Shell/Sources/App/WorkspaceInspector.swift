import Editing
import DataUI
import PixelUI
import Voxel
import Meshing
import MapsCore
import SwiftUI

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
                    Text(editing.brushModel.pointerTool == .select ? session.scenePlayer.selected?.name ?? (editing.selection == nil && editing.virtualStructure == nil ? "Editor" : editing.selectionName) : editing.brushModel.pointerTool.rawValue).font(Appearance.body).lineLimit(1).help(editing.selectionName)
                    Text(session.input.prefersLook ? "Free look · Tab: cursor" : "Cursor · Tab: free look").font(Appearance.note)
                }
                Spacer(minLength: 0)
                Button { session.clearSelection() } label: { Image(systemName: "xmark") }
                    .frame(width: 28).help("Clear selection").disabled(session.scenePlayer.selected == nil && editing.selection == nil && editing.virtualStructure == nil || editing.busy)
            }.padding(4).frame(height: 36)
            ScrollView {
                VStack(spacing: 0) {
                    PointerTools(editing: editing,includesWholeStructure: session.scenePlayer.selected == nil,session: session).padding(8)
                    if editing.brushModel.pointerTool == .select,let player = session.scenePlayer.selected {
                        ProjectionPanel(projections: editing.projections,session: session)
                        VStack(alignment: .leading,spacing: 8) {
                            Text("Saved player").font(Appearance.note)
                            if let position = player.position { PositionCoordinates(position: position) }
                            HStack(spacing: 4) {
                                Button("Inventory") { session.editSelectedPlayer(tab: .inventory) }
                                Button("Ender chest") { session.editSelectedPlayer(tab: .inventory,inventoryKey: "EnderItems") }
                            }.buttonStyle(PixelButtonStyle(expands: true))
                            EntityTransformPanel(session: session)
                            Button("Edit player data") { session.editSelectedPlayer() }
                            PanelNote("Inventory and NBT belong to this player's saved profile.")
                        }.padding(8)
                    } else if editing.brushModel.pointerTool == .select,editing.selection != nil || editing.virtualStructure != nil {
                        selectionCoordinates.padding(.horizontal,8).padding(.bottom,8)
                        if editing.preview?.isPlacement == true || editing.isStamping {
                            ActionBar(editing: editing).placement.padding(8)
                        } else {
                            ProjectionPanel(projections: editing.projections,session: session)
                        }
                        if editing.selectedEntity != nil { EntityTransformPanel(session: session) }
                        else if editing.virtualStructure == nil { BlockRotationPanel(editing: editing) }
                        SelectionActions(editing: editing,session: session).padding(8)
                        if editing.virtualStructure == nil { SelectionInformationPanel(editing: editing).padding(8) }
                        if editing.selectedEntity == nil,editing.virtualStructure == nil {
                            DisclosureGroup("Selection bounds and shape…") {
                                SelectionEditor(editing: editing,session: session)
                            }.padding(8)
                        }
                    } else if editing.brushModel.pointerTool == .select {
                        Text("Select a block or entity to inspect it").font(Appearance.note).padding(8)
                    }
                    if editing.brushModel.pointerTool == .select,session.scenePlayer.selected == nil { ClipboardPanel(editing: editing).padding(8) }
                    if session.cursorMode,!session.inspection.name.isEmpty,session.scenePlayer.selected == nil || !MapMarkerLayout.same(session.inspection.entity,session.scenePlayer.entity) {
                        CursorInspectionPanel(session: session,inspection: session.inspection,preview: session.inspection.preview)
                    }
                }
            }.frame(height: max(1,height-36)).clipped()
        }.frame(width: Appearance.panelWidth).background(Appearance.paper)
            .overlay(alignment: .trailing) { Rectangle().fill(Appearance.muted).frame(width: 1) }
    }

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
            HStack(spacing: 4) {
                Button {
                    if editing.selectedEntity != nil { session.entityTransform.activate(.move,in: session) }
                    else { editing.copy(.move) }
                } label: { ToolLabel("Move",.move) }.disabled(editing.virtualStructure != nil)
                Button { editing.deleteSelection() } label: { ToolLabel("Delete",.erase) }.disabled(editing.preview != nil)
            }
            Button { editing.copy(.stamp) } label: { ToolLabel("Duplicate",.copy) }
                .help("Place one copy or repeat with clicks and dragging. Esc finishes placement. Copy in Edit transfers content to another document.")
            Button("Edit in workspace…") { session.workshop.editSelected() }.disabled(session.isWorkshop)
            HStack(spacing: 4) {
                Menu("Export") {
                    Button("Structure…") { editing.exportSelection() }
                    Button("3D model…") { editing.exportModel() }
                }
                Button("NBT") { WorkspaceCommand.editData.perform(in: session) }.disabled(!WorkspaceCommand.editData.enabled(in: session))
                Button("Frame") { session.frameSelection() }.help("Move the camera to see the whole selection · F")
            }
        }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.fileBusy || editing.selection == nil && editing.virtualStructure == nil || editing.preview != nil)
    }
}
