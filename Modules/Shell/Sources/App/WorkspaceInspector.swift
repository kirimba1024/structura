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
            if showsDocumentContext { WorkspaceDocumentContext(session: session, editing: editing) }
            if !toolRailActive {
                PointerTools(editing: editing, session: session).buttons
                    .padding(.horizontal, Appearance.panelPadding).padding(.top, 4).padding(.bottom, 4)
            }
            if session.editorMode == .jigsaw {
                JigsawPanel(session: session).frame(maxHeight: .infinity)
            } else if session.paintCatalogShown {
                PaintWorkspace(session: session, editing: editing, height: height)
            } else {
                if editing.selectionModel.region != nil || session.canOrbitScene && !externalModel && !toolRailActive

                {
                    PixelActionGroup {
                        if let region = editing.selectionModel.region, let a = region.selected.a {
                            IconActionButton(
                                CommandIcon.back.symbol, title: "Back to selection",
                                detail:
                                    "Restore the outer region and its bounds: \(BlockSelection(a,region.selected.b ?? a).description). The contents stay unchanged."
                            ) { _ = editing.focusRegion() }
                        }

                        if session.canOrbitScene, !externalModel, !toolRailActive {
                            WorkspaceSceneNavigation(session: session, showsFrame: !hasFrameInContent)
                        }
                    }.padding(.horizontal, Appearance.panelPadding).padding(.vertical, 4)
                }
                if showsTransforms, !compactSelection {
                    SelectionTransformHeader(editing: editing, session: session)
                        .padding(.horizontal, Appearance.panelPadding).padding(.vertical, 4)
                }
                if session.editorMode == .terrain {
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

        }.frame(width: Appearance.panelWidth).frame(height: compactPlacement || compactSelection || session.paintCatalogShown ? nil : height)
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
                    ) { session.selectWholeStructure() }.disabled(!session.canSelectWholeStructure)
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
            && (session.scenePlayer.selected != nil || editing.selectedEntity != nil && editing.preview?.placement?.isEntityOnly != false)
    }

    private var regionSelected: Bool {
        showsSelectionComposition && editing.virtualStructure == nil
    }

    private var showsSelectionComposition: Bool {
        editing.selectedEntity == nil && editing.selectedGroup == nil && session.scenePlayer.selected == nil && (editing.selection?.volume ?? 0) > 1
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
            if !selectionOverlay {
                PixelActionGroup {
                    ForEach(availablePages, id: \.self) { value in
                        IconActionButton(value.symbol, title: value.title, detail: value.detail, selected: activePage == value) {
                            session.inspectorPage = value
                        }.frame(width: 28)
                    }
                }
            }
            if !externalModel, !regionSelected, activePage != .model, let identity = session.selectionIdentity {
                let target = SelectionInspectorTarget(editing: editing, player: session.scenePlayer.selected?.id)
                inspectorSurface("identity") {
                    ObjectIdentityHeader(
                        identity: identity, compact: true, identifier: inspectedEntity?.referenceIdentifier ?? editing.inspectionState?.name,
                        materials: editing.exportMaterials, entity: inspectedEntity,
                        activate: { frame in session.activateSelectionInformation(target, frame: frame) },
                        activationDetail: "Click to read this selection’s current data. Double-click to frame it.")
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
                inspectorSurface("information") { SelectionInformationPanel(editing: editing, session: session) }
            case .generation:
                inspectorSurface("generation") { StructureGenerationPanel(editing: editing) }
            case .cleanup:
                inspectorSurface("cleanup") { SelectionEditor(editing: editing, session: session) }
            }
        }.onChange(of: activePage, initial: true) { _, value in
            if value == .model { editing.projections.mode = .model }
        }
    }

    private var previewCaption: AnyView? {
        guard !externalModel, !regionSelected, let identity = session.selectionIdentity else { return nil }
        let target = SelectionInspectorTarget(editing: editing, player: session.scenePlayer.selected?.id)
        return AnyView(
            ObjectIdentityHeader(
                identity: identity, source: session.documentContextTitle, compact: true, showsSource: true,
                identifier: inspectedEntity?.referenceIdentifier ?? editing.inspectionState?.name, materials: editing.exportMaterials, entity: inspectedEntity,
                activate: { frame in session.activateSelectionInformation(target, frame: frame) },
                activationDetail: "Click to read this selection’s current data. Double-click to frame it."))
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
                CommandIcon.frameSelection.symbol, title: "Frame player · F",
                detail: "Move the camera to inspect this player without changing the saved position."
            ) { session.frameSelection() }
            IconActionButton(
                CommandIcon.properties.symbol, title: "Properties", detail: "Edit this player's properties, inventory, fields and Raw NBT in one editor."
            ) {
                WorkspaceCommand.editData.perform(in: session)
            }

        }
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
        case move, copy, isolate, properties, fill, selection, paste, frame, exportStructure, exportModel, delete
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
        let ending: Set<Action> = [.exportStructure, .exportModel, .delete]
        switch segment {
        case .all: return values
        case .operations: return values.filter { !ending.contains($0) }
        case .exports: return values.filter { ending.contains($0) }
        }
    }

    private var contextActions: [Action] {
        var result: [Action] = [.move, .copy, .paste, .isolate, .frame]
        if editing.selectedEntity == nil, editing.virtualStructure == nil {
            result.append(contentsOf: [.fill, .selection])
        }
        return result + [.properties, .exportStructure, .exportModel, .delete]
    }

    func command(_ action: Action) -> SelectionActionCommand {
        switch action {
        case .selection:
            button(
                CommandIcon.selectionOptions.symbol, title: "Selection options",
                detail: "Choose affected blocks and connected selections. Opening options does not change the document.",
                reason: editing.selectedEntity != nil || editing.virtualStructure != nil ? "Select existing blocks or a region first" : nil
            ) { session.openTools(.selection) }
        case .fill:
            button(
                CommandIcon.replaceBlocks.symbol, title: "Replace blocks",
                detail:
                    "Choose From and To for this selection. From All replaces every block; To Air clears matching blocks. The form stays open beside the scene during Preview.",
                reason: editing.selectedEntity != nil || editing.virtualStructure != nil ? "Select existing blocks or a region first" : nil
            ) { session.openReplacement() }
        case .frame:
            button(
                CommandIcon.frameSelection.symbol, title: "Frame selection · F",
                detail: "Find a clear camera view of this object without changing its position.",
                allowsPreview: contextual
            ) {
                session.frameSelection()
            }
        case .properties:
            button(
                CommandIcon.properties.symbol, title: "Properties", detail: "Edit this selection's properties, inventory, fields and Raw NBT in one editor.",
                reason: WorkspaceCommand.editData.disabledReason(in: session)
            ) { WorkspaceCommand.editData.perform(in: session) }
        case .move:
            button(
                CommandIcon.move.symbol, title: "Move",
                detail: "Move this selection with the scene handles or coordinates. Apply accepts the preview; Esc cancels it.",
                reason: editing.virtualStructure == nil
                    ? editing.selectionCaptureUnavailable : "A virtual structure has no source blocks to move; use Copy and Paste to place copies"
            ) {
                if editing.selectedEntity != nil { session.entityTransform.activate(in: session) } else { session.copySelection(.move) }
            }
        case .copy:
            button(
                CommandIcon.copy.symbol, title: "Copy · ⌘C",
                detail: "Keep a reusable copy on the clipboard. The original stays in place; Paste can reuse it elsewhere."
                    + (editing.trimCopyMargins && editing.selectedEntity == nil ? " Empty margins are trimmed." : ""),
                reason: editing.copyUnavailable
            ) { session.copySelection() }
        case .isolate:
            button(
                CommandIcon.copyToIsolate.symbol, title: DocumentSession.isolateSelectionTitle, detail: DocumentSession.isolateSelectionDetail,
                reason: session.isolateSelectionUnavailable, allowsPreview: true
            ) { session.isolateSelection() }
        case .paste:
            button(
                CommandIcon.paste.symbol, title: "Paste · ⌘V",
                detail: "Place the clipboard contents with a cursor preview. The same copy can be pasted more than once.",
                reason: session.availableClipboard == nil ? "Copy a selection or import a structure first" : nil
            ) { session.pasteClipboard() }
        case .exportStructure:
            button(
                CommandIcon.exportStructure.symbol, title: "Export structure",
                detail: "Write this selection to a new Minecraft structure file. Export does not change the source document.",
                reason: editing.selectionExportUnavailable
            ) { editing.exportSelection() }
        case .exportModel:
            button(
                CommandIcon.exportModel.symbol, title: "Export 3D model",
                detail: "Export the accepted geometry and textures of this selection for use in another 3D application.",
                reason: editing.selectionExportUnavailable
            ) { editing.exportModel() }
        case .delete:
            button(
                editing.virtualStructure == nil ? CommandIcon.delete.symbol : CommandIcon.cancel.symbol,
                title: editing.virtualStructure == nil ? "Delete selection" : "Dismiss virtual structure",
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
        return editing.selection == nil && editing.selectedGroup == nil && editing.virtualStructure == nil && session.scenePlayer.selected == nil
            ? "Select an object or region first" : nil
    }
}
