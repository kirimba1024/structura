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
            PointerTools(editing: editing,includesWholeStructure: session.scenePlayer.selected == nil,session: session,includesApplyMode: false).buttons
                .padding(.horizontal,8).padding(.top,8).padding(.bottom,4)
            HStack(spacing: 4) {
                ApplyModeToggle(editing: editing)
                Spacer(minLength: 0)
                if session.canOrbitScene {
                    Button("Fit") { session.frameSelection() }.help("Frame selection · F\nFind a clear view of the selected object without moving it.")
                    Button("−") { session.zoomStructure(factor: 1.25) }.accessibilityLabel("Zoom out").help("Zoom out\nMove the camera farther from the object; its size stays unchanged.")
                    Button("+") { session.zoomStructure(factor: 0.8) }.accessibilityLabel("Zoom in").help("Zoom in\nMove the camera closer to inspect the object.")
                }
                if let entity = editing.selectedEntity,EntityEquipmentEditing.supports(entity.data) {
                    Button { session.openDataEditor(entities: true,tab: .inventory) } label: { Image(systemName: "tshirt") }
                        .frame(width: 28).disabled(!WorkspaceCommand.editEntities.enabled(in: session))
                        .accessibilityLabel("Equipment").help("Equipment\nInspect and change this entity's held items and armor.")
                }
                if let entry = editing.exportMaterials?.guide?.entry(editing.selectedEntity?.referenceIdentifier ?? editing.selectionModel.selectionState?.name ?? "") {
                    ResourceInfoButton(entry: entry)
                } else if editing.selectedEntity == nil,(editing.selection?.volume ?? 0) > 1 {
                    SelectionCompositionButton(editing: editing)
                }
                Button {
                    if editing.preview != nil { EditorCommand.cancel.perform(in: session) }
                    else if session.paintCatalogShown || editing.brushModel.pointerTool != .select { session.choosePointerTool(.select) }
                    else { session.clearSelection() }
                } label: { Image(systemName: "xmark") }
                    .frame(width: 28).accessibilityLabel("Clear selection or close tool")
                    .help("Clear selection or close tool · Esc\nCancel the preview first, then close the active tool or clear the selected object. Accepted edits stay in the document.")
                    .disabled(editing.busy)
            }.frame(height: 28).padding(.horizontal,8).padding(.bottom,4)
            if let identity {
                VStack(alignment: .leading,spacing: 2) {
                    HStack(alignment: .firstTextBaseline,spacing: 4) {
                        Text(identity.title).font(Appearance.body).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(identity.kind).font(Appearance.note).foregroundStyle(Appearance.muted).lineLimit(1)
                    }
                    Text(identity.detail).font(Appearance.note).lineLimit(2).frame(maxWidth: .infinity,alignment: .topLeading)
                }
                .frame(height: 56,alignment: .top).padding(.horizontal,8).padding(.top,4).help(identity.help)
            }
            if session.paintCatalogShown || editing.brushModel.pointerTool == .paint {
                paintPanel
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        if editing.preview != nil { previewActions }
                        if let region = editing.selectionModel.region,let a = region.selected.a {
                            Button("Back to selection · \(BlockSelection(a,region.selected.b ?? a).description)") { _ = editing.focusRegion() }.font(Appearance.note)
                        }
                        if editing.preview?.isPlacement == true || editing.isStamping {
                            ActionBar(editing: editing).placement
                        } else if editing.brushModel.pointerTool == .erase {
                            PointerTools(editing: editing,session: session,includesApplyMode: false,showsToolButtons: false)
                        } else if session.scenePlayer.selected != nil {
                            ProjectionPanel(projections: editing.projections,session: session,panelWidth: Appearance.panelWidth-16,previewHeight: previewHeight,compact: true)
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
                                ProjectionPanel(projections: editing.projections,session: session,panelWidth: Appearance.panelWidth-16,previewHeight: previewHeight,compact: true)
                            }
                            if tab == "Info" {
                                if let entry = editing.exportMaterials?.guide?.entry(editing.selectedEntity?.referenceIdentifier ?? editing.selectionModel.selectionState?.name ?? "") {
                                    ResourceGuideCard(entry: entry,showsSummary: false)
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
                Text(editing.preview?.isPlacement == true || editing.isStamping ? editing.placementName : session.paletteTab == .blocks ? ObjectNames.display(editing.materialModel.blockIdentifier) : "Choose "+(session.paletteTab == .entities ? "an entity" : session.paletteTab == .items ? "an item" : "an effect"))
                    .font(Appearance.note).lineLimit(1).frame(maxWidth: .infinity,alignment: .leading)
                if editing.preview?.isPlacement == true || editing.isStamping || session.paletteTab == .blocks {
                Button {
                    if editing.preview == nil,!editing.isStamping,session.paletteTab == .blocks { session.choosePointerTool(.paint) }
                    brushSettingsShown.toggle()
                } label: { Image(systemName: "slider.horizontal.3") }.help("Placement settings\nChange the brush shape, size or placement coordinates. These settings affect the next edit.")
                    .accessibilityLabel("Placement settings")
                    .popover(isPresented: $brushSettingsShown) {
                        ScrollView {
                            if editing.preview?.isPlacement == true || editing.isStamping { ActionBar(editing: editing).placement.padding(8) }
                            else { PointerTools(editing: editing,session: session,includesApplyMode: false,showsToolButtons: false).padding(8) }
                        }.frame(width: 320,height: 400).background(Appearance.paper)
                    }
                }
            }.padding(.horizontal,8)
            HStack(spacing: 4) {
                if editing.preview != nil {
                    previewActions
                } else if session.paletteTab == .blocks,!editing.isStamping {
                    Button("Place") { editing.brushModel.placeBlocks = true }.buttonStyle(PixelButtonStyle(expands: true,selected: editing.brushModel.placeBlocks))
                        .help("Place blocks\nAdd blocks against the pointed face. This builds outward from the existing surface.")
                    Button("Replace") { editing.brushModel.placeBlocks = false }.buttonStyle(PixelButtonStyle(expands: true,selected: !editing.brushModel.placeBlocks))
                        .help("Replace blocks\nChange the blocks under the pointer without adding a layer in front of the surface.")
                    Stepper("Size \(editing.brushModel.brushSize)",value: $editing[dynamicMember: \.brushModel.brushSize],in: 1...17).font(Appearance.note)
                        .help("Brush size\n1 changes one block. Larger values extend the brush around the pointed block.")
                }
            }.frame(height: 28).padding(.horizontal,8).disabled(editing.busy || editing.brushModel.strokeActive)
            if session.canOrbitScene,session.paletteTab == .blocks {
                Stepper("Build plane Y: \(editing.buildPlaneY ?? 0)",value: Binding(get: { editing.buildPlaneY ?? 0 },set: { editing.brushModel.planeY = $0 }),in: editing.height.minimum...editing.height.maximum-1)
                    .font(Appearance.note).padding(.horizontal,8).disabled(editing.preview != nil || editing.isStamping || editing.brushModel.strokeActive || editing.busy)
            }
            Text(editing.preview != nil ? "Apply to place · Esc cancels" : editing.isStamping || editing.brushModel.applyImmediately ? "Click to place · Undo reverses" : "Click to preview · Apply to place")
                .font(Appearance.note).lineLimit(1).padding(.horizontal,8).frame(maxWidth: .infinity,alignment: .leading)
            ScenePalette(session: session,embedded: true).frame(maxWidth: .infinity,maxHeight: .infinity)
        }
    }

    private var previewActions: some View {
        HStack(spacing: 4) {
            Button("Apply") { EditorCommand.apply.perform(in: session) }
                .buttonStyle(PixelButtonStyle(expands: true,selected: true)).disabled(!EditorCommand.apply.enabled(in: session))
                .help(EditorCommand.apply.hint+(EditorCommand.apply.disabledReason(in: session).map { "\n"+$0 } ?? ""))
            Button("Cancel") { EditorCommand.cancel.perform(in: session) }.buttonStyle(PixelButtonStyle(expands: true))
                .disabled(!EditorCommand.cancel.enabled(in: session)).help(EditorCommand.cancel.hint)
        }.frame(height: 28)
    }

    private var identity: SelectionIdentity? {
        if let player = session.scenePlayer.selected {
            return SelectionIdentity(title: player.name,kind: "Player",detail: "A saved player profile. Inspect inventory, equipment and position; Save player writes this profile.")
        }
        if let selected = editing.selectionIdentity { return selected }
        if let source = editing.structure {
            let size = editing.documentBounds?.dimensions ?? source.bounds.dimensions
            return SelectionIdentity(title: source.file.lastPathComponent,kind: "Structure",detail: "\(size.x) × \(size.y) × \(size.z) blocks. Select an object to inspect it, or choose Paint to build.")
        }
        return nil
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
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(),spacing: 4),count: 7),spacing: 4) {
            IconActionButton("viewfinder",title: "Frame selection · F",detail: "Find a clear camera view of this object without changing its position.") { session.frameSelection() }
            IconActionButton("cube.transparent",title: editing.isolation == nil ? "Isolate selection" : "Show world",detail: "Inspect the selected object in the main scene with the surrounding world hidden. Click again to return.",enabled: session.canIsolateSelection,selected: editing.isolation != nil) { session.isolateSelection() }
            IconActionButton("slider.horizontal.3",title: "Properties",detail: "Edit the selected object's saved properties. Advanced provides the complete NBT data.",enabled: WorkspaceCommand.editData.enabled(in: session)) { session.openDataEditor() }
            IconActionButton("shippingbox",title: "Inventory",detail: "Inspect and edit the contents of this container.",enabled: hasInventory && WorkspaceCommand.editData.enabled(in: session)) { session.openDataEditor(tab: .inventory) }
            IconActionButton("move.3d",title: "Move",detail: "Move this selection with the scene handles or coordinates. Apply accepts the preview; Esc cancels it.",enabled: editing.virtualStructure == nil) {
                if editing.selectedEntity != nil { session.entityTransform.activate(.move,in: session) }
                else { editing.copy(.move) }
            }
            IconActionButton("plus.square.on.square",title: "Duplicate",detail: "Place repeated copies with the cursor. Each accepted copy can be undone. Esc finishes duplication.") { editing.copy(.stamp) }
            IconActionButton("trash",title: "Delete selection",detail: "Remove the selected blocks or entity from the document. Undo restores them.") { editing.deleteSelection() }
            IconActionButton("doc.on.doc",title: "Copy · ⌘C",detail: "Keep a reusable copy on the clipboard. The original stays in place; Paste can reuse it elsewhere.") { editing.copy(.copy) }
            IconActionButton("doc.on.clipboard",title: "Paste · ⌘V",detail: "Place the clipboard contents with a cursor preview. The same copy can be pasted more than once.",enabled: editing.clipboard != nil) { editing.paste(followCursor: true) }
            IconActionButton("square.stack.3d.up",title: "Inspect all sides",detail: "Open the six orthographic views to inspect the selected object's shape and hidden sides.") { session.openTools(.structure) }
            IconActionButton("square.and.pencil",title: "Edit copy",detail: "Open a separate editable draft of this structure. The source changes only when you place the edited copy back.",enabled: !session.isWorkshop && (editing.regionRequest != nil || editing.virtualStructure != nil)) { session.workshop.editSelected() }
            IconActionButton("curlybraces",title: "Edit NBT",detail: "Open the complete saved data, including fields without a dedicated form. Changes wait for acceptance.",enabled: WorkspaceCommand.editData.enabled(in: session)) { session.openDataEditor(tab: .nbt) }
            IconActionButton("square.and.arrow.up",title: "Export structure",detail: "Write this selection to a new Minecraft structure file. The source world stays in memory until Save.") { editing.exportSelection() }
            IconActionButton("shippingbox.and.arrow.backward",title: "Export 3D model",detail: "Export the visible geometry and textures of this selection for use in another 3D application.") { editing.exportModel() }
        }.disabled(editing.busy || editing.fileBusy || editing.selection == nil && editing.virtualStructure == nil || editing.preview != nil)
    }

    private var hasInventory: Bool {
        if let object = editing.selectionModel.selectionObject,InventoryEditing.containsInventory(object) { return true }
        return editing.selectionModel.selectionState.map { ContainerSchema.isBlock(identifier: $0.name) } ?? false
    }
}
