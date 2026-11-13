import DataUI
import Document
import Editing
import MapsCore
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct WorkspaceInspector: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    let height: CGFloat
    let showsDocumentContext: Bool
    let externalModel: Bool
    let selectionOverlay: Bool
    let selectionDetailsOnly: Bool
    let contentWidth: CGFloat
    private let initialPage: InspectorPage
    @Environment(\.workspaceToolRailActive) private var toolRailActive
    @Environment(\.pixelOverlayControls) private var overlayControls

    init(
        session: DocumentSession, editing: EditingSession, height: CGFloat, initialPage: InspectorPage = .model, showsDocumentContext: Bool = true,
        externalModel: Bool = false, selectionOverlay: Bool = false, selectionDetailsOnly: Bool = false,
        contentWidth: CGFloat = Appearance.panelContentWidth
    ) {
        self.session = session
        self.editing = editing
        self.height = height
        self.showsDocumentContext = showsDocumentContext
        self.externalModel = externalModel
        self.selectionOverlay = selectionOverlay
        self.selectionDetailsOnly = selectionDetailsOnly
        self.contentWidth = contentWidth
        self.initialPage = initialPage
    }

    var body: some View {
        if selectionDetailsOnly {
            ContentSizedScrollView(maximumHeight: height) {
                inspectorContent(availableHeight: height).frame(width: contentWidth, alignment: .leading).padding(Appearance.panelPadding)
            }
        } else {
            inspectorBody
        }
    }

    private var inspectorBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsDocumentContext { WorkspaceDocumentContext(session: session, editing: editing, showsReturn: !externalModel) }
            if !toolRailActive {
                PointerTools(editing: editing, session: session).buttons
                    .padding(.horizontal, Appearance.panelPadding).padding(.top, 4).padding(.bottom, 4)
            }
            if session.editorMode == .jigsaw {
                JigsawPanel(session: session).frame(maxHeight: .infinity)
            } else {
                if editing.selectionModel.region != nil || session.canOrbitScene && !externalModel && !toolRailActive
                    || !toolRailActive && hasEquipment
                {
                    PixelActionGroup {
                        if let region = editing.selectionModel.region, let a = region.selected.a {
                            IconActionButton(
                                "arrow.left", title: "Back to selection",
                                detail:
                                    "Restore the outer region and its bounds: \(BlockSelection(a,region.selected.b ?? a).description). The contents stay unchanged."
                            ) { _ = editing.focusRegion() }
                        }

                        if session.canOrbitScene, !externalModel, !toolRailActive {
                            WorkspaceSceneNavigation(session: session, showsFrame: !hasFrameInContent)
                        }
                        if !toolRailActive, hasEquipment { equipmentAction }
                    }.padding(.horizontal, Appearance.panelPadding).padding(.vertical, 4)
                }
                if showsTransforms, !compactSelection {
                    SelectionTransformHeader(editing: editing, session: session)
                        .padding(.horizontal, Appearance.panelPadding).padding(.vertical, 4)
                }
                if session.paintCatalogShown {
                    paintPanel
                } else if session.editorMode == .terrain {
                    terrainPanel
                } else if compactPlacement {
                    placementPanel
                } else {
                    if overlayControls {
                        ContentSizedScrollView(maximumHeight: height) { scrollContents(availableHeight: height) }
                            .workspaceToolFrame("layout.context.scroll")
                    } else {
                        GeometryReader { geometry in
                            ScrollView { scrollContents(availableHeight: geometry.size.height) }
                        }.frame(maxHeight: .infinity).clipped()
                    }
                }
            }

        }.frame(width: Appearance.panelWidth).frame(height: compactPlacement || compactSelection ? nil : height)
            .frame(maxHeight: height).clipped()
            .background(overlayControls ? Color.clear : Appearance.paper)
            .overlay(alignment: .trailing) { if !overlayControls { Rectangle().fill(Appearance.muted).frame(width: 1) } }
    }

    private func scrollContents(availableHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if compactSelection {
                if editing.selectedGroup == nil, editing.selection != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil {
                    inspectorContent(availableHeight: availableHeight)
                }
                if showsTransforms { SelectionTransformHeader(editing: editing, session: session) }
            }
            if freshPlacement || editing.isStamping {
                PlacementSettings(editing: editing, session: session)
            } else if session.selectedPointerTool == .erase {
                PointerTools(editing: editing, session: session)
            } else if session.scenePlayer.selected != nil {
                playerActions
                if !compactSelection { inspectorContent(availableHeight: availableHeight) }
            } else if editing.selectedGroup != nil {
                EntityGroupPanel(editing: editing, session: session)
            } else if editing.selection != nil || editing.virtualStructure != nil {
                if editing.virtualStructure != nil { inspectorSurface("coordinates") { selectionCoordinates } }
                if !toolRailActive { SelectionActions(editing: editing, session: session) }
                if !compactSelection { inspectorContent(availableHeight: availableHeight) }
            } else {
                if editing.structure != nil {
                    IconActionButton(
                        "square.dashed", title: "Select whole structure", detail: "Select the entire structure. This changes only the selection."
                    ) { editing.selectDocument() }
                }
                inspectorSurface("clipboard") { ClipboardPanel(editing: editing, session: session) }
                if session.cursorMode, !session.inspection.name.isEmpty {
                    inspectorSurface("cursor") {
                        CursorInspectionPanel(session: session, inspection: session.inspection, preview: session.inspection.preview)
                    }
                }
            }
        }.frame(width: Appearance.panelContentWidth, alignment: .leading).padding(.horizontal, Appearance.panelPadding).padding(.vertical, 4)
            .environment(\.workspaceToolFrameScope, overlayControls ? "overlay.context.scroll." : nil)
    }

    private var freshPlacement: Bool { editing.preview?.placement.map { $0.source == nil } == true }
    private var compactPlacement: Bool { overlayControls && !session.paintCatalogShown && (freshPlacement || editing.isStamping) }
    private var compactSelection: Bool { overlayControls && session.selectedPointerTool == .select }

    private var showsTransforms: Bool {
        editing.virtualStructure == nil && !editing.isStamping
            && (session.scenePlayer.selected != nil || editing.selectedEntity != nil && editing.preview?.placement?.clipboard.isEntityOnly != false)
    }

    private var regionSelected: Bool {
        showsSelectionComposition && editing.virtualStructure == nil
    }

    private var showsSelectionComposition: Bool {
        editing.selectedEntity == nil && session.scenePlayer.selected == nil && (editing.selection?.volume ?? 0) > 1
    }

    private var hasFrameInContent: Bool {
        guard session.editorMode != .paint, session.selectedPointerTool != .erase, !freshPlacement, !editing.isStamping else { return false }
        return session.scenePlayer.selected != nil || editing.selection != nil || editing.virtualStructure != nil
    }

    private var availablePages: [InspectorPage] {
        InspectorPage.available(in: session, editing: editing)
    }

    private var activePage: InspectorPage {
        let current = selectionDetailsOnly ? session.selectionInspectorPage : selectionOverlay ? .model : (session.inspectorPage ?? initialPage)
        return availablePages.contains(current) ? current : .model
    }

    private func inspectorSurface<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        content().background(Appearance.paper)
            .workspaceToolFrame(overlayControls ? "overlay.context.scroll." + name : nil)
            .environment(\.workspaceToolFrameScope, nil)
    }

    private func inspectorContent(availableHeight: CGFloat) -> some View {
        let caption = previewCaption
        let maximum: CGFloat? =
            toolRailActive && editing.virtualStructure == nil
            ? max(0, availableHeight - Appearance.controlHeight - 16 - (session.scenePlayer.selected == nil ? 0 : Appearance.controlHeight + 8)) : nil
        let preview = ProjectionPanel(
            projections: editing.projections, session: session, panelWidth: Appearance.panelContentWidth, previewHeight: previewHeight, allowsExpansion: false,
            compact: true, showsHeader: false, caption: caption, maximumHeight: maximum)
        return VStack(alignment: .leading, spacing: 8) {
            if !selectionOverlay || !selectionDetailsOnly && toolRailActive && hasEquipment {
                PixelActionGroup {
                    if !selectionOverlay {
                        ForEach(availablePages, id: \.self) { value in
                            IconActionButton(value.symbol, title: value.title, detail: value.detail, selected: activePage == value) {
                                session.inspectorPage = value
                            }.frame(width: 28)
                        }
                    }
                    if !selectionDetailsOnly, toolRailActive, hasEquipment { equipmentAction }

                }
            }
            if !externalModel, !regionSelected, activePage != .model, let identity = session.selectionIdentity {
                let instance = InspectedInstance(in: session)
                inspectorSurface("identity") {
                    ObjectIdentityHeader(
                        identity: identity, compact: true, identifier: inspectedEntity?.referenceIdentifier ?? editing.inspectionState?.name,
                        materials: editing.exportMaterials, entity: inspectedEntity,
                        activate: instance.map { target in { frame in session.activateInstance(target, frame: frame) } },
                        unavailable: instance?.unavailable ?? (instance == nil ? "This preview has no placed instance." : nil))
                }
            }
            switch activePage {
            case .model:
                if !externalModel { inspectorSurface("preview") { preview } }
            case .textures:
                inspectorSurface("textures") {
                    ResourceTexturesPanel(
                        states: textureStates, entity: inspectedEntity, materials: editing.exportMaterials, failed: { editing.fail($0) },
                        export: session.exportTexture)
                }
            case .info:
                if showsSelectionComposition {
                    inspectorSurface("composition") { SelectionCompositionPanel(projections: editing.projections, materials: editing.exportMaterials) }
                    inspectorSurface("information") { SelectionInformationPanel(editing: editing, session: session) }
                } else if let entry = editing.exportMaterials?.guide?.entry(inspectedEntity?.referenceIdentifier ?? editing.inspectionState?.name ?? "") {
                    inspectorSurface("reference") {
                        ResourceReference(
                            entry: entry, materials: editing.exportMaterials, embedded: true, entity: inspectedEntity, failed: { editing.fail($0) },
                            selectedDetails: AnyView(
                                SelectionInformationPanel(
                                    editing: editing, session: session, showsIdentifier: false, showsKnownFacts: false, showsActions: false)),
                            selectedActions: AnyView(SelectionInformationPanel(editing: editing, session: session).actions))
                    }
                } else {
                    inspectorSurface("information") { SelectionInformationPanel(editing: editing, session: session) }
                }
            case .analysis:
                if let result = editing.currentAnalysis {
                    inspectorSurface("analysis") { SelectionAnalysisPanel(result: result, materials: editing.exportMaterials) }
                }
            case .generation:
                inspectorSurface("generation") { StructureGenerationPanel(editing: editing) }
            case .cleanup:
                inspectorSurface("cleanup") { SelectionEditor(editing: editing, session: session) }
            }
        }.onChange(of: activePage, initial: true) { _, value in
            if value == .model { editing.projections.mode = .model }
            if value == .analysis, editing.currentAnalysis == nil { editing.analyzeSelection() }
        }
    }

    private var hasEquipment: Bool {
        session.selectedPointerTool == .select && editing.selectedEntity.map { EntityEquipmentEditing.supports($0.data) } == true
    }

    private var equipmentAction: some View {
        Button {
            session.openDataEditor(entities: true, tab: .inventory)
        } label: {
            ActionIcon("tshirt")
        }
        .frame(width: Appearance.controlHeight).disabled(!WorkspaceCommand.editEntities.enabled(in: session))
        .accessibilityLabel("Equipment").hoverHint("Equipment\nInspect and change this entity's held items and armor.")
    }

    private var previewCaption: AnyView? {
        guard !externalModel, !regionSelected, let identity = session.selectionIdentity else { return nil }
        let instance = InspectedInstance(in: session)
        return AnyView(
            ObjectIdentityHeader(
                identity: identity, source: session.documentContextTitle, compact: true, showsSource: true,
                identifier: inspectedEntity?.referenceIdentifier ?? editing.inspectionState?.name, materials: editing.exportMaterials, entity: inspectedEntity,
                activate: instance.map { target in { frame in session.activateInstance(target, frame: frame) } },
                unavailable: instance?.unavailable ?? (instance == nil ? "This preview has no placed instance." : nil)))
    }

    private var inspectedEntity: WorldEntity? { editing.preview?.displayedEntity ?? session.scenePlayer.selectedEntity ?? editing.selectedEntity }

    private var textureStates: [BlockState] {
        guard inspectedEntity == nil else { return [] }
        if let state = editing.inspectionState, editing.selection?.volume == 1 { return [state] }
        return (editing.projections.composition?.materials ?? []).map { BlockState(name: $0.id, properties: [:]) }
    }

    private var playerActions: some View {
        PixelActionGroup {
            IconActionButton(
                "camera.viewfinder", title: "Frame player · F", detail: "Move the camera to inspect this player without changing the saved position."
            ) { session.frameSelection() }
            IconActionButton("slider.horizontal.3", title: "Player properties", detail: "Open this player's saved properties and data.") {
                session.editSelectedPlayer()
            }
            IconActionButton("shippingbox", title: "Player inventory", detail: "Inspect and change this player's held and stored items.") {
                session.editSelectedPlayer(tab: .inventory)
            }
        }
    }

    private var paintPanel: some View {
        VStack(alignment: .leading, spacing: 4) {
            if freshPlacement || editing.isStamping {
                placementPanel
            } else {
                HStack(spacing: 4) {
                    if session.paletteTab == .blocks {
                        PixelPicker(
                            title: "Paint operation", selection: $editing[dynamicMember: \.brushModel.placeBlocks], values: [true, false],
                            label: { $0 ? "Place" : "Replace" }
                        ).fixedSize().hoverHint(
                            editing.brushModel.placeBlocks
                                ? "Place blocks\nAdd blocks against the pointed face, building outward from the existing surface."
                                : "Replace blocks\nChange the blocks under the pointer without adding a layer in front of the surface."
                        )
                        Text("Size").font(Appearance.note)
                        PixelIntegerStepper(
                            "Brush size", value: $editing[dynamicMember: \.brushModel.brushWidth], range: 1...33, step: 2,
                            detail: "Width in blocks: 1, 3, 5…33. 1 changes one block; even widths round up to keep the brush centered."
                        ).frame(width: 96)
                        Text("blocks").font(Appearance.note)
                    }
                    IconActionButton(
                        "slider.horizontal.3", title: "Paint material and conditions",
                        detail: "Show or hide the mixture, block properties, build plane and destination conditions below the catalog.",
                        selected: session.inspectorBrushSettingsShown
                    ) {
                        session.inspectorBrushSettingsShown.toggle()
                    }
                    .disabled(session.paletteTab != .blocks)
                }.frame(maxWidth: .infinity, alignment: .leading).frame(height: Appearance.controlHeight).padding(.horizontal, Appearance.panelPadding)
                    .padding(.top, toolRailActive ? 0 : Appearance.panelPadding)
                    .disabled(editing.busy || editing.preview != nil || editing.brushModel.strokeActive)
                if session.paletteTab == .blocks {
                    PointerTools(editing: editing, session: session).brushGeometry.padding(.horizontal, Appearance.panelPadding)
                }
            }
            ScenePalette(session: session, embedded: true).frame(maxWidth: .infinity, maxHeight: .infinity)
                .workspaceToolFrame(overlayControls ? "overlay.context.catalog" : nil).environment(\.workspaceToolFrameScope, nil)
            if session.inspectorBrushSettingsShown, session.paletteTab == .blocks, !freshPlacement, !editing.isStamping {
                Rectangle().fill(Appearance.muted).frame(height: 1)
                ContentSizedScrollView(maximumHeight: min(240, max(Appearance.controlHeight * 2, height * 0.4))) {
                    paintSettings.padding(Appearance.panelPadding)
                }
            }
        }
    }

    private var paintSettings: some View {
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            BlockMixturePanel(
                identifier: $editing[dynamicMember: \.materialModel.blockIdentifier], expression: $editing[dynamicMember: \.materialModel.mixture],
                seed: $editing[dynamicMember: \.materialModel.mixtureSeed], gradient: $editing[dynamicMember: \.materialModel.gradient],
                materials: editing.exportMaterials)
            HStack(spacing: Appearance.grid) {
                Text("Build plane Y").font(Appearance.note)
                PixelIntegerField(
                    "Build plane Y",
                    value: Binding(get: { editing.buildPlaneY ?? editing.editingBounds?.lower.y ?? 0 }, set: { editing.brushModel.planeY = $0 }),
                    range: editing.height.minimum...editing.height.maximum - 1, detail: "Placement height in empty space. This guide is not saved as blocks."
                ).frame(width: 64)
            }
            BlockConditionsPanel(
                expression: $editing[dynamicMember: \.materialModel.filterExpression], materials: editing.exportMaterials,
                height: editing.height.minimum...editing.height.maximum - 1, reference: editing.materialModel.blockIdentifier, title: "Paint destination blocks"
            )
        }.disabled(
            reason: editing.busy || editing.fileBusy
                ? "Wait for the current operation to finish"
                : editing.preview != nil
                    ? "Apply or cancel the current preview first" : editing.brushModel.strokeActive ? "Finish or cancel the brush stroke first" : nil)
    }

    private var placementPanel: some View {
        PlacementSettings(editing: editing, session: session)
            .padding(.horizontal, Appearance.panelPadding)
            .environment(\.workspaceToolFrameScope, overlayControls ? "overlay.context.scroll." : nil)
    }

    private var terrainPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            TerrainBrushPanel(editing: editing)
            Spacer(minLength: 0)
        }.padding(Appearance.panelPadding)
    }

    private var previewHeight: CGFloat { min(280, max(120, height - 380)) }

    private var selectionCoordinates: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let virtual = editing.virtualStructure {
                Text("Virtual structure · \(virtual.value.size.x) × \(virtual.value.size.y) × \(virtual.value.size.z)")
                if let origin = virtual.origin { PositionCoordinates(position: origin.vector, integral: true, label: "Source") }
            } else if editing.selectedEntity != nil {
                EntityTransformPanel(session: session, compact: true)
            } else if let selection = editing.selection {
                if selection.volume == 1 {
                    PositionCoordinates(position: selection.lower.vector, integral: true)
                } else {
                    let center = (selection.lower.vector + selection.upper.vector + SIMD3(repeating: 1)) / 2
                    Text(selection.description)
                    PositionCoordinates(position: center, label: "Center")
                    PositionCoordinates(position: selection.lower.vector, integral: true, label: "From")
                    PositionCoordinates(position: selection.upper.vector, integral: true, label: "To")
                }
            }
        }.font(Appearance.note).monospacedDigit().textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }

}

struct SelectionActionCommand {
    let symbol: String
    let title: String
    let detail: String
    let disabledReason: String?
    let perform: () -> Void
}

struct SelectionActions: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession
    var columns = 7
    var contextual = false
    enum Segment { case all, operations, exports }
    var segment = Segment.all
    enum Action: CaseIterable, Hashable {
        case move, copy, copyTrimmed, sample, isolate, inventory, fill, selection, extrude, duplicate, paste, frame, nbt, exportStructure, exportModel, delete
    }

    var body: some View {
        PixelActionGroup(columns: contextual ? nil : columns) { controls }
    }

    var controls: some View {
        ForEach(actions, id: \.self) { action in
            let value = command(action)
            IconActionButton(value.symbol, title: value.title, detail: value.detail, disabledReason: value.disabledReason, action: value.perform)
                .workspaceToolFrame("control." + value.title)
        }
    }

    var actions: [Action] {
        let values = contextual ? contextActions : Action.allCases
        let ending: Set<Action> = [.nbt, .exportStructure, .exportModel, .delete]
        switch segment {
        case .all: return values
        case .operations: return values.filter { !ending.contains($0) }
        case .exports: return values.filter { ending.contains($0) }
        }
    }

    private var contextActions: [Action] {
        var result: [Action] = [.move, .copy, .duplicate, .isolate, .frame]
        if editing.selectedEntity == nil, editing.virtualStructure == nil {
            result.append(contentsOf: editing.selection?.volume == 1 ? [.sample, .fill, .selection, .extrude] : [.fill, .selection, .extrude, .copyTrimmed])
            if editing.selectionHasInventory { result.append(.inventory) }
        }
        return result + [.nbt, .exportStructure, .exportModel, .delete]
    }

    func command(_ action: Action) -> SelectionActionCommand {
        switch action {
        case .selection:
            button(
                "selection.pin.in.out", title: "Selection shape and connectivity",
                detail: "Choose which blocks inside this region are affected. Selection options do not change document contents.",
                reason: editing.selectedEntity != nil || editing.virtualStructure != nil ? "Select existing blocks or a region first" : nil
            ) { session.openTools(.selection) }
        case .extrude:
            button(
                "square.3.layers.3d", title: "Extrude and nudge",
                detail: "Repeat a thin block selection or move its contents by one block. Each accepted edit can be undone.",
                reason: editing.selectedEntity != nil || editing.virtualStructure != nil ? "Select existing blocks or a region first" : nil
            ) { session.openTools(.extrusion) }
        case .fill:
            button(
                "paintbrush.pointed", title: "Replace blocks",
                detail:
                    "Choose From and To for this selection. From All replaces every block; To Air clears matching blocks. The form stays open beside the scene during Preview.",
                reason: editing.selectedEntity != nil || editing.virtualStructure != nil ? "Select existing blocks or a region first" : nil
            ) { session.openReplacement() }
        case .frame:
            button(
                "camera.viewfinder", title: "Frame selection · F", detail: "Find a clear camera view of this object without changing its position.",
                allowsPreview: contextual
            ) {
                session.frameSelection()
            }
        case .inventory:
            button(
                "shippingbox", title: "Inventory", detail: "Inspect and edit this object's stored items. The actions in the data editor accept the changes.",
                reason: inventoryUnavailable
            ) { session.openDataEditor(tab: .inventory) }
        case .move:
            button(
                "move.3d", title: "Move", detail: "Move this selection with the scene handles or coordinates. Apply accepts the preview; Esc cancels it.",
                reason: editing.virtualStructure == nil
                    ? editing.selectionCaptureUnavailable : "A virtual structure has no source blocks to move; use Duplicate to place copies"
            ) {
                if editing.selectedEntity != nil { session.entityTransform.activate(.move, in: session) } else { session.copySelection(.move) }
            }
        case .copy:
            button(
                "doc.on.doc", title: "Copy · ⌘C", detail: "Keep a reusable copy on the clipboard. The original stays in place; Paste can reuse it elsewhere.",
                reason: editing.selectionCaptureUnavailable
            ) { session.copySelection() }
        case .copyTrimmed:
            button(
                "crop", title: "Copy trimmed",
                detail: "Copy the selected build without empty margins. The source stays unchanged; Paste places the trimmed copy.",
                reason: editing.selectedEntity != nil || editing.virtualStructure != nil
                    ? "Select existing blocks or a region first" : editing.selectionCaptureUnavailable
            ) { editing.preparePlacementClipboard(trimOnly: true) }
        case .isolate:
            button(
                "square.on.square.dashed", title: "Copy to Isolate",
                detail: "Open an independent copy of this selection. The source stays unchanged; existing room changes are reviewed before replacement.",
                reason: session.isolateSelectionUnavailable, allowsPreview: true
            ) { SelectionCopyToIsolateButton(session: session).perform() }
        case .sample:
            button(
                "eyedropper", title: "Use this block for painting",
                detail: "Choose this block and its exact states as the paint material. This does not change the selected block.",
                reason: editing.selectedEntity != nil || editing.selection?.volume != 1 || editing.selectionModel.selectionState == nil
                    ? "Select one known block first" : editing.preview != nil ? "Finish or cancel the current preview first" : nil
            ) { session.useSelectedBlockForPainting() }
        case .duplicate:
            button(
                "plus.square.on.square", title: "Duplicate",
                detail: "Use this selection as the Paint content. Click for one copy or drag for a stroke. Choose any resource or tool to continue editing.",
                reason: editing.selectionCaptureUnavailable
            ) { session.copySelection(.duplicate) }
        case .paste:
            button(
                "doc.on.clipboard", title: "Paste · ⌘V",
                detail: "Place the clipboard contents with a cursor preview. The same copy can be pasted more than once.",
                reason: editing.clipboard == nil ? "Copy a selection or import a structure first" : nil
            ) { session.pasteClipboard() }
        case .nbt:
            button(
                "curlybraces", title: contextual ? "Raw NBT" : "NBT",
                detail:
                    "Open the complete saved data, including fields without a dedicated form. Changes wait for acceptance. For a block region, this edits only corner A.",
                reason: WorkspaceCommand.editData.disabledReason(in: session)
            ) { session.openDataEditor(tab: .nbt) }
        case .exportStructure:
            button(
                "square.and.arrow.up", title: "Export structure",
                detail: "Write this selection to a new Minecraft structure file. Export does not change the source document."
            ) { editing.exportSelection() }
        case .exportModel:
            button(
                "shippingbox.and.arrow.backward", title: "Export 3D model",
                detail: "Export the visible geometry and textures of this selection for use in another 3D application."
            ) { editing.exportModel() }
        case .delete:
            button(
                "trash", title: editing.virtualStructure == nil ? "Delete selection" : "Dismiss virtual structure",
                detail: editing.virtualStructure == nil
                    ? "Remove the selected blocks and entities inside, or only the selected entity. Preview waits for Apply; Immediate applies now. Undo restores the contents."
                    : "Clear this prepared virtual structure from the inspector. No document blocks are removed.",
                reason: editing.virtualStructure == nil ? EditorCommand.delete.disabledReason(in: session) : nil
            ) { editing.deleteSelection() }
        }
    }

    private func button(
        _ symbol: String, title: String, detail: String, reason: String? = nil, allowsPreview: Bool = false,
        perform: @escaping () -> Void
    )
        -> SelectionActionCommand
    {
        SelectionActionCommand(
            symbol: symbol, title: title, detail: detail,
            disabledReason: allowsPreview ? reason : commonUnavailable ?? reason, perform: perform)
    }

    private var commonUnavailable: String? {
        if !session.canNavigateWorkspace { return "Open an active world or structure first" }
        if editing.busy || editing.fileBusy { return "Wait for the current edit or file operation to finish" }
        if editing.preview != nil || editing.brushModel.strokeActive || session.entityTransform.hasPlayerPreview {
            return "Finish or cancel the current preview or stroke first"
        }
        return editing.selection == nil && editing.virtualStructure == nil ? "Select an object or region first" : nil
    }

    var inventoryUnavailable: String? {
        if let reason = WorkspaceCommand.editData.disabledReason(in: session) { return reason }
        return editing.selectionHasInventory ? nil : "This selection has no supported container inventory. Equipment is available through the armor icon."
    }
}
