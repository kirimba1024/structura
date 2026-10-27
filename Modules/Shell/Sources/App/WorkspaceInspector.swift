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
    let showsDocumentContext: Bool
    let externalModel: Bool
    @State private var page = InspectorPage.model
    @State private var brushSettingsShown = false

    init(session: DocumentSession,editing: EditingSession,height: CGFloat,initialPage: InspectorPage = .model,showsDocumentContext: Bool = true,externalModel: Bool = false) {
        self.session = session; self.editing = editing; placing = editing.placement; self.height = height
        self.showsDocumentContext = showsDocumentContext; self.externalModel = externalModel
        _page = State(initialValue: initialPage)
    }

    var body: some View {
        Group {
            if session.application.jigsaw.shown {
                JigsawPanel(session: session).frame(width: Appearance.panelWidth, height: height)
            } else { inspectorBody }
        }
    }

    private var inspectorBody: some View {
        VStack(spacing: 0) {
            if showsDocumentContext { WorkspaceDocumentContext(session: session,editing: editing,showsReturn: !externalModel) }
            PointerTools(editing: editing,session: session).buttons
                .padding(.horizontal,Appearance.panelPadding).padding(.top,4).padding(.bottom,4)
            HStack(spacing: 4) {
                ApplyModeToggle(editing: editing,session: session)
                if let region = editing.selectionModel.region,let a = region.selected.a {
                    IconActionButton("arrow.uturn.backward",title: "Back to selection",detail: "Restore the outer region and its bounds: \(BlockSelection(a,region.selected.b ?? a).description). The contents stay unchanged.") { _ = editing.focusRegion() }
                }
                Spacer(minLength: 0)
                if session.canOrbitScene,!externalModel {
                    if !hasFrameInContent {
                        IconActionButton("viewfinder",title:"Frame selection · F",detail:"Fit the selected object in the scene.") { session.frameSelection() }
                    }
                    IconActionButton("minus.magnifyingglass",title:"Zoom out",detail:"Move the camera farther from the structure.") { session.zoomStructure(factor: 1.25) }.accessibilityLabel("Zoom out")
                    IconActionButton("plus.magnifyingglass",title:"Zoom in",detail:"Move the camera closer to the structure.") { session.zoomStructure(factor: 0.8) }.accessibilityLabel("Zoom in")
                }
                if let entity = editing.selectedEntity,EntityEquipmentEditing.supports(entity.data) {
                    Button { session.openDataEditor(entities: true,tab: .inventory) } label: { Image(systemName: "tshirt") }
                        .frame(width: 28).disabled(!WorkspaceCommand.editEntities.enabled(in: session))
                        .accessibilityLabel("Equipment").hoverHint("Equipment\nInspect and change this entity's held items and armor.")
                }
                Button {
                    if editing.preview != nil { EditorCommand.cancel.perform(in: session) }
                    else if session.selectedPointerTool != .select { session.choosePointerTool(.select) }
                    else { session.clearSelection() }
                } label: { Image(systemName: "xmark") }
                    .frame(width: 28).accessibilityLabel("Clear selection or close tool")
                    .hoverHint("Clear selection or close tool · Esc\nCancel the preview first, then close the active tool or clear the selected object. Accepted edits stay in the document.")
                    .disabled(editing.busy)
            }.frame(height: 28).padding(.horizontal,Appearance.panelPadding)
            if session.editorMode == .paint {
                paintPanel
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        if editing.preview != nil {
                            placementError
                        }
                        if editing.preview?.isPlacement == true || editing.isStamping {
                            PlacementSettings(editing: editing)
                        } else if session.selectedPointerTool == .erase {
                            PointerTools(editing: editing,session: session)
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
                            if editing.structure != nil { IconActionButton("square.dashed",title:"Select whole structure",detail:"Select the entire structure. This changes only the selection.") { editing.selectDocument() } }
                            ClipboardPanel(editing: editing,session: session)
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

    private var hasFrameInContent: Bool {
        guard session.editorMode != .paint,session.selectedPointerTool != .erase,editing.preview?.isPlacement != true,!editing.isStamping else { return false }
        return session.scenePlayer.selected != nil || editing.selection != nil || editing.virtualStructure != nil
    }

    private var availablePages: [InspectorPage] {
        var pages: [InspectorPage] = [.model,.textures,.info]
        if editing.virtualStructure == nil,editing.selectedEntity == nil { pages.append(session.scenePlayer.selected == nil ? .rotation : .position) }
        if editing.selectedEntity == nil,session.scenePlayer.selected == nil,editing.virtualStructure == nil { pages.append(.shape) }
        return pages
    }

    private var activePage: InspectorPage { availablePages.contains(page) ? page : .model }

    private var inspectorContent: some View {
        let preview = ProjectionPanel(projections: editing.projections,session: session,panelWidth: Appearance.panelContentWidth,previewHeight: previewHeight,compact: true,showsHeader: false)
        return VStack(alignment: .leading,spacing: 8) {
            if let identity = session.selectionIdentity {
                ObjectIdentityHeader(identity: identity,compact: true,identifier: inspectedEntity?.referenceIdentifier ?? editing.inspectionState?.name,materials: editing.exportMaterials,entity: inspectedEntity)
            }
            HStack(spacing: 4) {
                ForEach(availablePages,id: \.self) { value in
                    IconActionButton(value.symbol,title: value.title,detail: value.detail,selected: activePage == value) {
                        page = value
                    }.frame(width: 28)
                }
                Spacer(minLength: 0)
                if activePage == .model,!externalModel { preview.controls }
            }
            switch activePage {
            case .model: if !externalModel { preview }
            case .textures:
                ResourceTexturesPanel(states: textureStates,entity: inspectedEntity,materials: editing.exportMaterials,failed: { editing.fail($0) },export: session.exportTexture)
            case .info:
                if editing.selectedEntity == nil,session.scenePlayer.selected == nil,(editing.selection?.volume ?? 0) > 1 {
                    SelectionCompositionPanel(projections: editing.projections,materials: editing.exportMaterials)
                    SelectionInformationPanel(editing: editing,session: session)
                } else if let entry = editing.exportMaterials?.guide?.entry(inspectedEntity?.referenceIdentifier ?? editing.inspectionState?.name ?? "") {
                    ResourceReference(entry: entry,materials: editing.exportMaterials,embedded: true,entity: inspectedEntity,failed: { editing.fail($0) },
                        selectedDetails: AnyView(SelectionInformationPanel(editing: editing,session: session,showsIdentifier: false,showsKnownFacts: false,showsActions: false)),
                        selectedActions: AnyView(SelectionInformationPanel(editing: editing,session: session).actions))
                } else { SelectionInformationPanel(editing: editing,session: session) }
            case .position:
                EntityTransformPanel(session: session)
            case .rotation:
                BlockRotationPanel(editing: editing)
            case .shape:
                SelectionEditor(editing: editing,session: session,includesBounds: false)
                ClipboardPanel(editing: editing,session: session,showsActions: false)
            }
        }.onChange(of: activePage,initial: true) { _,value in
            if value == .model { editing.projections.mode = .model }
        }
    }

    private var inspectedEntity: WorldEntity? { editing.preview?.displayedEntity ?? session.scenePlayer.selectedEntity ?? editing.selectedEntity }

    private var textureStates: [BlockState] {
        guard inspectedEntity == nil else { return [] }
        if let state = editing.inspectionState,editing.selection?.volume == 1 { return [state] }
        return (editing.projections.composition?.materials ?? []).map { BlockState(name: $0.id,properties: [:]) }
    }

    private var playerActions: some View {
        HStack(spacing: 4) {
            IconActionButton("viewfinder",title: "Frame player · F",detail: "Move the camera to inspect this player without changing the saved position.") { session.frameSelection() }
            IconActionButton("cube.transparent",title: "Isolate player",detail: session.isolateSelectionUnavailable ?? "Inspect the current selection without creating a document.",enabled: session.canIsolateSelection) { session.isolateSelection() }
            IconActionButton("slider.horizontal.3",title: "Player properties",detail: "Open this player's saved properties and data.") { session.editSelectedPlayer() }
            IconActionButton("shippingbox",title: "Player inventory",detail: "Inspect and change this player's held and stored items.") { session.editSelectedPlayer(tab: .inventory) }
        }
    }

    private var paintPanel: some View {
        VStack(spacing: 4) {
            if session.paletteTab == .blocks || editing.preview?.isPlacement == true || editing.isStamping {
                HStack(spacing: 4) {
                    if editing.preview?.isPlacement != true,!editing.isStamping,session.paletteTab == .blocks {
                        PixelPicker(title: "Operation",selection: $editing[dynamicMember: \.brushModel.brushOperation],values: BrushOperation.allCases)
                            .disabled(editing.busy || editing.preview != nil || editing.brushModel.strokeActive)
                            .hoverHint("Brush operation\nPaint places or replaces blocks. Raise, Lower, Level and Smooth edit the ground. A completed stroke is one Undo.")
                    } else {
                        Text(editing.placementName)
                            .font(Appearance.note).lineLimit(1).frame(maxWidth: .infinity,alignment: .leading)
                    }
                    if editing.preview?.isPlacement == true || editing.isStamping || session.paletteTab == .blocks && !editing.usesTerrainBrush {
                        Button {
                            if editing.preview == nil,!editing.isStamping,session.paletteTab == .blocks { session.choosePointerTool(.paint) }
                            brushSettingsShown.toggle()
                        } label: { Image(systemName: "slider.horizontal.3") }.hoverHint("Placement settings\nChange brush details or placement coordinates. These settings affect the next edit.")
                            .accessibilityLabel("Placement settings")
                            .hintPopover(isPresented: $brushSettingsShown) {
                                ScrollView {
                                    if editing.preview?.isPlacement == true || editing.isStamping { PlacementSettings(editing: editing).padding(8) }
                                    else { PointerTools(editing: editing,session: session).padding(8) }
                                }.frame(width: 320,height: 400).background(Appearance.paper)
                            }
                    }
                }.frame(height: Appearance.controlHeight).padding(.horizontal,Appearance.panelPadding)
            }
            if editing.preview != nil || session.paletteTab == .blocks && !editing.isStamping {
                HStack(spacing: 4) {
                    if session.paletteTab == .blocks,!editing.isStamping {
                        if !editing.usesTerrainBrush {
                            IconActionButton("plus",title: "Place blocks",detail: "Add blocks against the pointed face, building outward from the existing surface.",selected: editing.brushModel.placeBlocks) { editing.brushModel.placeBlocks = true }
                            IconActionButton("arrow.triangle.2.circlepath",title: "Replace blocks",detail: "Change the blocks under the pointer without adding a layer in front of the surface.",selected: !editing.brushModel.placeBlocks) { editing.brushModel.placeBlocks = false }
                        }
                        Stepper("Size \(editing.brushModel.brushSize)",value: $editing[dynamicMember: \.brushModel.brushSize],in: 1...17).font(Appearance.note)
                            .hoverHint("Brush size\n1 changes one block. Larger values extend the brush around the pointed block.")
                    }
                }.frame(height: 28).padding(.horizontal,Appearance.panelPadding).disabled(editing.busy || editing.preview != nil || editing.brushModel.strokeActive)
            }
            placementError.padding(.horizontal,Appearance.panelPadding)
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

    @ViewBuilder private var placementError: some View {
        if let message = editing.statusModel.actionError ?? (editing.preview == nil ? nil : EditorCommand.apply.disabledReason(in: session)) {
            Text(message).font(Appearance.note).foregroundStyle(.red)
                .lineLimit(2).frame(maxWidth: .infinity,alignment: .topLeading).hoverHint(message)
        }
    }

    private var previewHeight: CGFloat { min(280,max(120,height-380)) }

    private var selectionCoordinates: some View {
        VStack(alignment: .leading,spacing: 4) {
            if let virtual = editing.virtualStructure {
                Text("Virtual structure · \(virtual.value.size.x) × \(virtual.value.size.y) × \(virtual.value.size.z)")
                if let origin = virtual.origin { PositionCoordinates(position: origin.vector,integral: true,label: "Source") }
            } else if editing.selectedEntity != nil {
                EntityTransformPanel(session: session,compact: true)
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
    private enum Action: CaseIterable,Hashable {
        case move,copy,inventory,fill,duplicate,paste,frame,isolate,nbt,exportStructure,exportModel,delete
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Appearance.controlHeight),spacing: Appearance.grid),count: 6),alignment: .leading,spacing: Appearance.grid) {
            ForEach(Action.allCases,id: \.self) { action($0) }
        }.frame(maxWidth: .infinity,alignment: .leading).frame(height: Appearance.controlHeight*2+Appearance.grid,alignment: .top)
    }

    private func action(_ action: Action) -> IconActionButton {
        switch action {
        case .fill:
            button("paintbrush.pointed",title: "Fill or replace blocks",detail: "Choose a material and prepare a fill or replacement for this selection. Opening the options does not change blocks.",reason: editing.selectedEntity != nil || editing.virtualStructure != nil ? "Select existing blocks or a region first" : nil) { session.openTools(.blocks) }
        case .frame:
            button("viewfinder",title: "Frame selection · F",detail: "Find a clear camera view of this object without changing its position.") { session.frameSelection() }
        case .isolate:
            button("cube.transparent",title: "Isolate selection",detail: "Inspect and edit the current selection in the same document. Undo and Save belong to its source.",reason: session.isolateSelectionUnavailable) { session.isolateSelection() }
        case .inventory:
            button("shippingbox",title: "Inventory",detail: "Inspect and edit this object's stored items. The actions in the data editor accept the changes.",reason: inventoryUnavailable) { session.openDataEditor(tab: .inventory) }
        case .move:
            button("move.3d",title: "Move",detail: "Move this selection with the scene handles or coordinates. Apply accepts the preview; Esc cancels it.",reason: editing.virtualStructure == nil ? editing.selectionCaptureUnavailable : "A virtual structure has no source blocks to move; use Duplicate to place copies") {
                if editing.selectedEntity != nil { session.entityTransform.activate(.move,in: session) }
                else { session.copySelection(.move) }
            }
        case .copy:
            button("doc.on.doc",title: "Copy · ⌘C",detail: "Keep a reusable copy on the clipboard. The original stays in place; Paste can reuse it elsewhere.",reason: editing.selectionCaptureUnavailable) { session.copySelection() }
        case .duplicate:
            button("plus.square.on.square",title: "Duplicate",detail: "Place repeated copies with the cursor. Each accepted copy can be undone. Esc finishes duplication.",reason: editing.selectionCaptureUnavailable) { session.copySelection(.stamp) }
        case .paste:
            button("doc.on.clipboard",title: "Paste · ⌘V",detail: "Place the clipboard contents with a cursor preview. The same copy can be pasted more than once.",reason: editing.clipboard == nil ? "Copy a selection or import a structure first" : nil) { session.pasteClipboard() }
        case .nbt:
            button("curlybraces",title: "NBT",detail: "Open the complete saved data, including fields without a dedicated form. Changes wait for acceptance. For a block region, this edits only corner A.",reason: WorkspaceCommand.editData.disabledReason(in: session)) { session.openDataEditor(tab: .nbt) }
        case .exportStructure:
            button("square.and.arrow.up",title: "Export structure",detail: "Write this selection to a new Minecraft structure file. Export does not change the source document.") { editing.exportSelection() }
        case .exportModel:
            button("shippingbox.and.arrow.backward",title: "Export 3D model",detail: "Export the visible geometry and textures of this selection for use in another 3D application.") { editing.exportModel() }
        case .delete:
            button("trash",title: editing.virtualStructure == nil ? "Delete selection" : "Dismiss virtual structure",detail: editing.virtualStructure == nil ? "Remove the selected blocks and entities inside, or only the selected entity. Preview waits for Apply; Immediate applies now. Undo restores the contents." : "Clear this prepared virtual structure from the inspector. No document blocks are removed.",reason: editing.virtualStructure == nil ? EditorCommand.delete.disabledReason(in: session) : nil) { editing.deleteSelection() }
        }
    }

    private func button(_ symbol: String,title: String,detail: String,reason: String? = nil,selected: Bool = false,perform: @escaping () -> Void) -> IconActionButton {
        IconActionButton(symbol,title: title,detail: detail,selected: selected,disabledReason: commonUnavailable ?? reason,action: perform)
    }

    private var commonUnavailable: String? {
        if !session.canNavigateWorkspace { return "Open an active world or structure first" }
        if editing.busy || editing.fileBusy { return "Wait for the current edit or file operation to finish" }
        if editing.preview != nil || editing.brushModel.strokeActive || session.entityTransform.hasPlayerPreview { return "Finish or cancel the current preview or stroke first" }
        return editing.selection == nil && editing.virtualStructure == nil ? "Select an object or region first" : nil
    }

    var inventoryUnavailable: String? {
        if let reason = WorkspaceCommand.editData.disabledReason(in: session) { return reason }
        return editing.selectionHasInventory ? nil : "This selection has no supported container inventory. Equipment is available through the armor icon."
    }
}
