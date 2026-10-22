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
    @State private var page = InspectorPage.model
    @State private var brushSettingsShown = false

    init(session: DocumentSession,editing: EditingSession,height: CGFloat,initialPage: InspectorPage = .model) {
        self.session = session; self.editing = editing; placing = editing.placement; self.height = height
        _page = State(initialValue: initialPage)
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceDocumentContext(session: session,editing: editing)
            PointerTools(editing: editing,includesWholeStructure: session.scenePlayer.selected == nil,session: session,includesApplyMode: false).buttons
                .padding(.horizontal,Appearance.panelPadding).padding(.top,8).padding(.bottom,4)
            HStack(spacing: 4) {
                ApplyModeToggle(editing: editing)
                Spacer(minLength: 0)
                if session.canOrbitScene {
                    Button("Fit") { session.frameSelection() }.hoverHint("Frame selection · F\nFind a clear view of the selected object without moving it.")
                    Button("−") { session.zoomStructure(factor: 1.25) }.accessibilityLabel("Zoom out").hoverHint("Zoom out\nMove the camera farther from the object; its size stays unchanged.")
                    Button("+") { session.zoomStructure(factor: 0.8) }.accessibilityLabel("Zoom in").hoverHint("Zoom in\nMove the camera closer to inspect the object.")
                }
                if let entity = editing.selectedEntity,EntityEquipmentEditing.supports(entity.data) {
                    Button { session.openDataEditor(entities: true,tab: .inventory) } label: { Image(systemName: "tshirt") }
                        .frame(width: 28).disabled(!WorkspaceCommand.editEntities.enabled(in: session))
                        .accessibilityLabel("Equipment").hoverHint("Equipment\nInspect and change this entity's held items and armor.")
                }
                if let entry = editing.exportMaterials?.guide?.entry(editing.selectedEntity?.referenceIdentifier ?? editing.selectionModel.selectionState?.name ?? "") {
                    ResourceInfoButton(entry: entry,materials: editing.exportMaterials)
                } else if editing.selectedEntity == nil,(editing.selection?.volume ?? 0) > 1 {
                    SelectionCompositionButton(editing: editing)
                }
                Button {
                    if editing.preview != nil { EditorCommand.cancel.perform(in: session) }
                    else if session.paintCatalogShown || editing.brushModel.pointerTool != .select { session.choosePointerTool(.select) }
                    else { session.clearSelection() }
                } label: { Image(systemName: "xmark") }
                    .frame(width: 28).accessibilityLabel("Clear selection or close tool")
                    .hoverHint("Clear selection or close tool · Esc\nCancel the preview first, then close the active tool or clear the selected object. Accepted edits stay in the document.")
                    .disabled(editing.busy)
            }.frame(height: 28).padding(.horizontal,Appearance.panelPadding).padding(.bottom,4)
            if session.paintCatalogShown || editing.brushModel.pointerTool == .paint {
                paintPanel
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        if editing.preview != nil {
                            previewActions
                            placementInstruction
                        }
                        if let region = editing.selectionModel.region,let a = region.selected.a {
                            Button("Back to selection · \(BlockSelection(a,region.selected.b ?? a).description)") { _ = editing.focusRegion() }.font(Appearance.note)
                        }
                        if editing.preview?.isPlacement == true || editing.isStamping {
                            ActionBar(editing: editing).placement
                        } else if editing.brushModel.pointerTool == .erase {
                            PointerTools(editing: editing,session: session,includesApplyMode: false,showsToolButtons: false)
                        } else if session.scenePlayer.selected != nil {
                            playerActions
                            inspectorContent
                        } else if editing.selection != nil || editing.virtualStructure != nil {
                            if editing.selectedEntity == nil,editing.virtualStructure == nil {
                                SelectionBoundsPanel(editing: editing,pick: { session.startSelecting() },compact: true)
                            } else { selectionCoordinates }
                            SelectionActions(editing: editing,session: session)
                            inspectorContent
                        } else {
                            Text("Select a block or entity to inspect it").font(Appearance.note)
                            if editing.structure != nil { Button("Select whole structure") { editing.selectDocument() } }
                            ClipboardPanel(editing: editing)
                            if session.cursorMode,!session.inspection.name.isEmpty {
                                CursorInspectionPanel(session: session,inspection: session.inspection,preview: session.inspection.preview)
                            }
                        }
                    }.frame(width: Appearance.panelContentWidth,alignment: .leading).padding(.horizontal,Appearance.panelPadding).padding(.vertical,4)
                }.frame(maxHeight: .infinity).clipped()
            }

        }.frame(width: Appearance.panelWidth,height: height).clipped().background(Appearance.paper)
            .overlay(alignment: .trailing) { Rectangle().fill(Appearance.muted).frame(width: 1) }
    }

    private var availablePages: [InspectorPage] {
        var pages: [InspectorPage] = [.model,.textures,.info]
        if editing.virtualStructure == nil { pages.append(.position) }
        if editing.selectedEntity == nil,session.scenePlayer.selected == nil,editing.virtualStructure == nil { pages.append(.shape) }
        return pages
    }

    private var activePage: InspectorPage { availablePages.contains(page) ? page : .model }

    private var inspectorContent: some View {
        let preview = ProjectionPanel(projections: editing.projections,session: session,panelWidth: Appearance.panelContentWidth,previewHeight: previewHeight,compact: true,showsHeader: false)
        return VStack(alignment: .leading,spacing: 8) {
            if let identity = session.selectionIdentity {
                ObjectIdentityHeader(identity: identity,compact: true,identifier: inspectedEntity?.referenceIdentifier ?? editing.selectionModel.selectionState?.name,materials: editing.exportMaterials)
            }
            HStack(spacing: 4) {
                ForEach(availablePages,id: \.self) { value in
                    IconActionButton(value.symbol,title: value.title,detail: value.detail,selected: activePage == value) {
                        page = value
                    }.frame(width: 28)
                }
                Spacer(minLength: 0)
                if activePage == .model { preview.controls }
            }
            switch activePage {
            case .model: preview
            case .textures:
                ResourceTexturesPanel(states: textureStates,entity: inspectedEntity,materials: editing.exportMaterials,failed: { editing.fail($0) })
            case .info:
                if editing.selectedEntity == nil,session.scenePlayer.selected == nil,(editing.selection?.volume ?? 0) > 1 {
                    SelectionCompositionPanel(projections: editing.projections,materials: editing.exportMaterials)
                } else if let entry = editing.exportMaterials?.guide?.entry(inspectedEntity?.referenceIdentifier ?? editing.selectionModel.selectionState?.name ?? "") {
                    ResourceReference(entry: entry,materials: editing.exportMaterials,embedded: true,entity: inspectedEntity,failed: { editing.fail($0) })
                }
                SelectionInformationPanel(editing: editing)
            case .position:
                if editing.selectedEntity != nil || session.scenePlayer.selected != nil { EntityTransformPanel(session: session) }
                else { BlockRotationPanel(editing: editing) }
            case .shape:
                SelectionEditor(editing: editing,session: session,includesBounds: false)
                ClipboardPanel(editing: editing,showsActions: false)
            }
        }.onChange(of: activePage,initial: true) { _,value in
            if value == .model { editing.projections.mode = .model }
        }
    }

    private var inspectedEntity: WorldEntity? { session.scenePlayer.selectedEntity ?? editing.selectedEntity }

    private var textureStates: [BlockState] {
        guard inspectedEntity == nil else { return [] }
        if let state = editing.selectionModel.selectionState,editing.selection?.volume == 1 { return [state] }
        return (editing.projections.composition?.materials ?? []).map { BlockState(name: $0.id,properties: [:]) }
    }

    private var playerActions: some View {
        HStack(spacing: 4) {
            IconActionButton("viewfinder",title: "Frame player · F",detail: "Move the camera to inspect this player without changing the saved position.") { session.frameSelection() }
            IconActionButton("cube.transparent",title: "Isolate player",detail: "Show this player with the surrounding world hidden. Esc returns to the world.",enabled: session.canIsolateSelection,selected: editing.isolation != nil) { session.isolateSelection() }
            IconActionButton("slider.horizontal.3",title: "Player properties",detail: "Open this player's saved properties and data.") { session.editSelectedPlayer() }
            IconActionButton("shippingbox",title: "Player inventory",detail: "Inspect and change this player's held and stored items.") { session.editSelectedPlayer(tab: .inventory) }
        }
    }

    private var paintPanel: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                if editing.preview?.isPlacement != true,!editing.isStamping,session.paletteTab == .blocks {
                    PixelPicker(title: "Operation",selection: $editing[dynamicMember: \.brushModel.brushOperation],values: BrushOperation.allCases)
                        .disabled(editing.busy || editing.preview != nil || editing.brushModel.strokeActive)
                        .hoverHint("Brush operation\nPaint places or replaces blocks. Raise, Lower, Level and Smooth edit the ground. A completed stroke is one Undo.")
                } else {
                    Text(editing.preview?.isPlacement == true || editing.isStamping ? editing.placementName : session.paletteTab == .blocks ? ObjectNames.display(editing.materialModel.blockIdentifier) : session.paletteTab.prompt)
                        .font(Appearance.note).lineLimit(1).frame(maxWidth: .infinity,alignment: .leading)
                }
                if editing.preview?.isPlacement == true || editing.isStamping || session.paletteTab == .blocks && !editing.usesTerrainBrush {
                Button {
                    if editing.preview == nil,!editing.isStamping,session.paletteTab == .blocks { session.choosePointerTool(.paint) }
                    brushSettingsShown.toggle()
                } label: { Image(systemName: "slider.horizontal.3") }.hoverHint("Placement settings\nChange the brush shape, size or placement coordinates. These settings affect the next edit.")
                    .accessibilityLabel("Placement settings")
                    .hintPopover(isPresented: $brushSettingsShown) {
                        ScrollView {
                            if editing.preview?.isPlacement == true || editing.isStamping { ActionBar(editing: editing).placement.padding(8) }
                            else { PointerTools(editing: editing,session: session,includesApplyMode: false,showsToolButtons: false).padding(8) }
                        }.frame(width: 320,height: 400).background(Appearance.paper)
                    }
                }
            }.frame(height: Appearance.controlHeight).padding(.horizontal,Appearance.panelPadding)
            HStack(spacing: 4) {
                if editing.preview != nil {
                    previewActions
                } else if session.paletteTab == .blocks,!editing.isStamping {
                    if !editing.usesTerrainBrush {
                        Button("Place") { editing.brushModel.placeBlocks = true }.buttonStyle(PixelButtonStyle(expands: true,selected: editing.brushModel.placeBlocks))
                            .hoverHint("Place blocks\nAdd blocks against the pointed face. This builds outward from the existing surface.")
                        Button("Replace") { editing.brushModel.placeBlocks = false }.buttonStyle(PixelButtonStyle(expands: true,selected: !editing.brushModel.placeBlocks))
                            .hoverHint("Replace blocks\nChange the blocks under the pointer without adding a layer in front of the surface.")
                    }
                    Stepper("Size \(editing.brushModel.brushSize)",value: $editing[dynamicMember: \.brushModel.brushSize],in: 1...17).font(Appearance.note)
                        .hoverHint("Brush size\n1 changes one block. Larger values extend the brush around the pointed block.")
                }
            }.frame(height: 28).padding(.horizontal,Appearance.panelPadding).disabled(editing.busy || editing.brushModel.strokeActive)
            if session.canOrbitScene,session.paletteTab == .blocks,!editing.usesTerrainBrush {
                Stepper("Build plane Y: \(editing.buildPlaneY ?? 0)",value: Binding(get: { editing.buildPlaneY ?? 0 },set: { editing.brushModel.planeY = $0 }),in: editing.height.minimum...editing.height.maximum-1)
                    .font(Appearance.note).padding(.horizontal,Appearance.panelPadding).disabled(editing.preview != nil || editing.isStamping || editing.brushModel.strokeActive || editing.busy)
            }
            placementInstruction.padding(.horizontal,Appearance.panelPadding)
            if editing.usesTerrainBrush,!editing.isStamping,session.paletteTab == .blocks {
                ScrollView {
                    PointerTools(editing: editing,session: session).terrainSettings.padding(Appearance.panelPadding)
                        .disabled(editing.busy || editing.preview != nil || editing.brushModel.strokeActive)
                }.frame(maxWidth: .infinity,maxHeight: .infinity)
            } else {
                ScenePalette(session: session,embedded: true).frame(maxWidth: .infinity,maxHeight: .infinity)
            }
        }
    }

    private var previewActions: some View {
        HStack(spacing: 4) {
            Button("Apply") { EditorCommand.apply.perform(in: session) }
                .buttonStyle(PixelButtonStyle(expands: true,selected: EditorCommand.apply.enabled(in: session))).disabled(!EditorCommand.apply.enabled(in: session))
                .hoverHint(EditorCommand.apply.hint+(EditorCommand.apply.disabledReason(in: session).map { "\n"+$0 } ?? ""))
            Button("Cancel") { EditorCommand.cancel.perform(in: session) }.buttonStyle(PixelButtonStyle(expands: true))
                .disabled(!EditorCommand.cancel.enabled(in: session)).hoverHint(EditorCommand.cancel.hint)
        }.frame(height: 28)
    }

    private var placementInstruction: some View {
        let reason = editing.statusModel.actionError ?? (editing.preview == nil ? nil : EditorCommand.apply.disabledReason(in: session))
        let message = reason ?? (editing.preview != nil ? "Apply to accept · Esc cancels" : session.palettePrompt.map { $0+" from the palette" } ?? (editing.brushModel.applyImmediately ? editing.isStamping ? "Click or drag · Undo per copy" : "Click or drag to \(editing.brushAction) · Undo per stroke" : "Click to preview · Apply to \(editing.isStamping ? "place" : editing.brushAction)"))
        return Text(message).font(Appearance.note).foregroundStyle(reason == nil ? Appearance.ink : .red)
            .lineLimit(2).frame(maxWidth: .infinity,minHeight: 32,maxHeight: 32,alignment: .topLeading).hoverHint(message)
    }

    private var previewHeight: CGFloat { min(280,max(120,height-380)) }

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
    @State var moreActionsShown = false

    private enum Action: CaseIterable,Hashable {
        case frame,isolate,properties,inventory,move,copy,duplicate,paste,editCopy,nbt,exportStructure,exportModel,delete
    }

    var body: some View {
        let primary = primaryActions
        return VStack(spacing: 4) {
            actionGrid(primary)
            if editing.selectedEntity == nil,editing.virtualStructure == nil,editing.selection != nil {
                button("paintbrush.pointed",label: "Fill / Replace…",title: "Fill or replace blocks",detail: "Choose a material and prepare a fill or replacement for this selection. No blocks change when you open these options.") { session.openTools(.blocks) }
            }
            DisclosureGroup("More actions",isExpanded: $moreActionsShown) {
                actionGrid(Action.allCases.filter { !primary.contains($0) })
            }
        }
    }

    private var primaryActions: [Action] {
        var actions: [Action]
        if editing.virtualStructure != nil { actions = [.copy,.duplicate,.editCopy,.exportStructure] }
        else if hasInventory { actions = [.move,.copy,.inventory,.properties] }
        else if editing.selectedEntity == nil,(editing.selection?.volume ?? 0) > 1 { actions = [.move,.copy,.duplicate,.isolate] }
        else { actions = [.move,.copy,.duplicate,.properties] }
        if editing.isolation != nil { actions[3] = .isolate }
        return actions
    }

    private func actionGrid(_ actions: [Action]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(),spacing: 4),count: 2),spacing: 4) {
            ForEach(actions,id: \.self) { action($0) }
        }
    }

    private func action(_ action: Action) -> IconActionButton {
        switch action {
        case .frame:
            button("viewfinder",label: "Frame",title: "Frame selection · F",detail: "Find a clear camera view of this object without changing its position.") { session.frameSelection() }
        case .isolate:
            button("cube.transparent",label: editing.isolation == nil ? "Isolate" : "Show world",title: editing.isolation == nil ? "Isolate selection" : "Show world",detail: "Edit this selection in the same document with its surroundings hidden. Show world returns to the full scene.",reason: session.canIsolateSelection ? nil : "Place this virtual structure in the document before isolating it",selected: editing.isolation != nil) { session.isolateSelection() }
        case .properties:
            button("slider.horizontal.3",label: "Properties",title: "Properties",detail: "Edit the selected object's properties. For a block region, this opens only corner A. Fields and Raw NBT provide the complete saved data.",reason: WorkspaceCommand.editData.disabledReason(in: session)) { session.openDataEditor() }
        case .inventory:
            button("shippingbox",label: "Inventory",title: "Inventory",detail: "Inspect and edit this object's stored items. The actions in the data editor accept the changes.",reason: inventoryUnavailable) { session.openDataEditor(tab: .inventory) }
        case .move:
            button("move.3d",label: "Move",title: "Move",detail: "Move this selection with the scene handles or coordinates. Apply accepts the preview; Esc cancels it.",reason: editing.virtualStructure == nil ? nil : "A virtual structure has no source blocks to move; use Duplicate to place copies") {
                if editing.selectedEntity != nil { session.entityTransform.activate(.move,in: session) }
                else { editing.copy(.move) }
            }
        case .copy:
            button("doc.on.doc",label: "Copy",title: "Copy · ⌘C",detail: "Keep a reusable copy on the clipboard. The original stays in place; Paste can reuse it elsewhere.") { editing.copy(.copy) }
        case .duplicate:
            button("plus.square.on.square",label: "Duplicate",title: "Duplicate",detail: "Place repeated copies with the cursor. Each accepted copy can be undone. Esc finishes duplication.") { editing.copy(.stamp) }
        case .paste:
            button("doc.on.clipboard",label: "Paste",title: "Paste · ⌘V",detail: "Place the clipboard contents with a cursor preview. The same copy can be pasted more than once.",reason: editing.clipboard == nil ? "Copy a selection or import a structure first" : nil) { editing.paste(followCursor: true) }
        case .editCopy:
            button("square.and.pencil",label: "Edit copy",title: "Edit copy",detail: "Open a separate editable draft of this structure. The source changes only when you place the edited copy back.",reason: session.isWorkshop ? "You are already editing a separate structure" : editing.regionRequest == nil && editing.virtualStructure == nil ? "Select a block region to edit as a separate structure" : nil) { session.workshop.editSelected() }
        case .nbt:
            button("curlybraces",label: "Edit NBT",title: "Edit NBT",detail: "Open the complete saved data, including fields without a dedicated form. Changes wait for acceptance. For a block region, this edits only corner A.",reason: WorkspaceCommand.editData.disabledReason(in: session)) { session.openDataEditor(tab: .nbt) }
        case .exportStructure:
            button("square.and.arrow.up",label: "Export…",title: "Export structure",detail: "Write this selection to a new Minecraft structure file. The source world stays in memory until Save.") { editing.exportSelection() }
        case .exportModel:
            button("shippingbox.and.arrow.backward",label: "3D model…",title: "Export 3D model",detail: "Export the visible geometry and textures of this selection for use in another 3D application.") { editing.exportModel() }
        case .delete:
            button("trash",label: editing.virtualStructure == nil ? "Delete" : "Dismiss",title: editing.virtualStructure == nil ? "Delete selection" : "Dismiss virtual structure",detail: editing.virtualStructure == nil ? "Remove the selected blocks and entities inside, or only the selected entity. Preview waits for Apply; Immediate applies now. Undo restores the contents." : "Clear this prepared virtual structure from the inspector. No document blocks are removed.",reason: editing.virtualStructure == nil ? EditorCommand.delete.disabledReason(in: session) : nil) { editing.deleteSelection() }
        }
    }

    private func button(_ symbol: String,label: String,title: String,detail: String,reason: String? = nil,selected: Bool = false,perform: @escaping () -> Void) -> IconActionButton {
        IconActionButton(symbol,label: label,title: title,detail: detail,selected: selected,disabledReason: commonUnavailable ?? reason,action: perform)
    }

    private var commonUnavailable: String? {
        if !session.canNavigateWorkspace { return "Open an active world or structure first" }
        if editing.busy || editing.fileBusy { return "Wait for the current edit or file operation to finish" }
        if editing.preview != nil || editing.brushModel.strokeActive || session.entityTransform.hasPlayerPreview { return "Finish or cancel the current preview or stroke first" }
        return editing.selection == nil && editing.virtualStructure == nil ? "Select an object or region first" : nil
    }

    var inventoryUnavailable: String? {
        if let reason = WorkspaceCommand.editData.disabledReason(in: session) { return reason }
        return hasInventory ? nil : "This selection has no supported container inventory. Equipment is available through the armor icon."
    }

    private var hasInventory: Bool {
        if let entity = editing.selectedEntity { return InventoryEditing.containsInventory(entity.data) }
        if let object = editing.selectionModel.selectionObject,InventoryEditing.containsInventory(object) { return true }
        return editing.selectionModel.selectionState.map { ContainerSchema.isBlock(identifier: $0.name) } == true
    }
}
