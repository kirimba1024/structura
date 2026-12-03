import Editing
import Foundation
import MapsCore
import Meshing
import Voxel
import WorldModel

enum WorkspaceCommand: CaseIterable, Hashable {
    case findObjects, players, diagnostics, editData, structure, selectionActions

    var title: String {
        switch self {
        case .findObjects: "Find objects…"
        case .players: "Players…"
        case .diagnostics: "Inspect crash report…"
        case .editData: "Properties…"
        case .structure: "Isolate · U"
        case .selectionActions: "Selection actions · I"
        }
    }

    var hint: String {
        switch self {
        case .findObjects: "Search\nFind blocks, entities and saved players by name, ID or UUID, then go to a result."
        case .players:
            "Saved players\nChoose a saved player profile to inspect its position, inventory and equipment. Players are separate from placeable entities."
        case .diagnostics: "Inspect crash report\nRead a Minecraft crash report to locate and inspect the affected world data."
        case .editData:
            "Properties\nEdit this selection's properties, inventory, fields and Raw NBT in one editor. For a region, choose Blocks or Entities explicitly; all tabs keep that data scope."
        case .structure: "Isolate · U\nOpen your independent room for building, opening and saving structures. Other pending work stays in its document."
        case .selectionActions: "Selection actions · I\nOpen actions and exact values near the selected object. Right-click opens the same menu."
        }
    }

    @MainActor func enabled(in session: DocumentSession) -> Bool { disabledReason(in: session) == nil }

    @MainActor func disabledReason(in session: DocumentSession) -> String? {
        if session.application.resourcesChanging { return "Wait for textures and models to finish updating" }
        if session.commandContext == .jigsaw { return "Jigsaw is view only" }
        if let restriction = session.workshop.documentCommandRestriction { return restriction }
        guard session.canNavigateWorkspace, let editing = session.editing else { return "Open an active world or structure first" }
        switch self {
        case .diagnostics: return nil
        case .selectionActions:
            if session.isFlying { return "Return to Cursor to use selection actions" }
            return session.selectionActionsTarget == nil ? "Use Select to choose a block, region or entity in the scene first" : nil
        case .structure: return session.isolateWorkspaceUnavailable
        case .findObjects: return session.editorModeUnavailable()
        case .players: return session.players.world == nil ? "Saved player profiles are available in world documents" : nil
        case .editData:
            if editing.busy || editing.fileBusy { return "Wait for the current edit or file operation to finish" }
            if editing.preview != nil || session.entityTransform.hasPlayerPreview { return "Apply or cancel the current preview first" }
            if editing.brushModel.strokeActive { return "Finish or cancel the brush stroke first" }
            if editing.virtualStructure != nil { return "Place the virtual structure before editing its saved data" }
            if editing.selection != nil || editing.selectedGroup != nil { return nil }
            if session.scenePlayer.selected != nil {
                return session.players.busy ? "Wait for the player profile to finish loading" : nil
            }
            return "Select an object or region first"
        }
    }

    @MainActor func perform(in session: DocumentSession) {
        guard enabled(in: session) else { return }
        switch self {
        case .selectionActions: session.toggleSelectionActions()
        case .findObjects: session.openSearch()
        case .players:
            session.releaseInput()
            session.sheet = .players
        case .diagnostics: session.openTools(.diagnostics)
        case .structure: session.showIsolate()
        case .editData:
            if session.editing?.selection == nil, session.scenePlayer.selected != nil { session.editSelectedPlayer() } else { session.openDataEditor() }
        }
    }
}

enum WorkspaceDestination: Equatable {
    case scene
    case map(OrthographicProjection?)
    case atlas
    case tools(ToolSection)
    case data(DataEditorContext)

    var dataContextID: UUID? { if case .data(let context) = self { context.id } else { nil } }
}

enum WorkspaceCommandContext: Equatable {
    case document, jigsaw
}

enum WorkspaceEditorMode { case select, paint, terrain, erase, search, jigsaw, wiki }

extension DocumentSession {
    var commandContext: WorkspaceCommandContext {
        workshop.isJigsawRoom || isJigsawWorkspace ? .jigsaw : .document
    }

    var showsScene: Bool {
        guard workshop.documentCommandRestriction == nil else { return false }
        if workshop.isJigsawRoom, workshop.activeEditor == nil, !isEmptyJigsaw { return false }
        switch destination {
        case .scene, .tools(.wiki), .tools(.search), .tools(.generation), .tools(.cleanup), .tools(.shape), .tools(.layers), .tools(.space), .tools(.bounds),
            .tools(.projections):
            return true
        default: return false
        }
    }
    var dataEditor: DataEditorContext? { if case .data(let context) = destination { context } else { nil } }
    var toolWorkspace: ToolSection? { if case .tools(let section) = destination { section } else { nil } }

    var editorMode: WorkspaceEditorMode? {
        if commandContext == .jigsaw { return .jigsaw }
        if case .scene = destination, let editing {
            return switch editing.brushModel.pointerTool {
            case .select: .select
            case .paint: .paint
            case .erase: .erase
            case .terrain: .terrain
            }
        }
        return switch destination {
        case .scene: nil
        case .tools(.search): .search
        case .tools(.wiki): .wiki
        default: nil
        }
    }

    var selectedPointerTool: PointerTool? {
        switch destination {
        case .scene, .tools(.wiki), .tools(.search): editing?.brushModel.pointerTool
        default: nil
        }
    }

    var isFlying: Bool { showsScene && input.prefersLook }

    var flyUnavailable: String? {
        if !canNavigateWorkspace || sheet != nil { return "Open an active scene and close the current dialog first" }
        if commandContext == .jigsaw, !isJigsawAssembly { return "Open a prepared assembly first" }
        return workshop.documentCommandRestriction
    }

    func chooseFly() {
        guard flyUnavailable == nil else { return }
        if !showsScene { showScene(preservingPreview: true) }
        startLooking()
    }

    var paintCatalogShown: Bool { showsScene && selectedPointerTool == .paint }
    var canPickScene: Bool {
        showsScene && commandContext != .jigsaw && selectedPointerTool == .select && editing?.preparingFile == false && editing?.fileSelection.running == false
            && (toolWorkspace != .search || editing?.preview == nil)
    }
    var canBrushScene: Bool {
        showsScene && commandContext != .jigsaw
            && (selectedPointerTool == .erase || selectedPointerTool == .terrain
                || selectedPointerTool == .paint && (editing?.isolation != nil || paletteTab == .blocks))
            && palettePrompt == nil && !palettePlacement.running && editing?.preparingFile == false && editing?.fileSelection.running == false
            && editing?.isStamping == false
            && editing?.preview?.isPlacement != true
    }
    var canManipulateScene: Bool {
        showsScene && toolWorkspace != .search && commandContext != .jigsaw && palettePrompt == nil && editing?.preparingFile == false
            && editing?.fileSelection.running == false
            && (canPickScene || toolWorkspace == .bounds || selectedPointerTool == .paint && editing?.preview?.isPlacement == true)
            && editing?.isStamping == false
    }
    var canChangeEditorMode: Bool {
        canChangeEditorMode(from: nil)
    }
    func canChangeEditorMode(from expectedSheet: WorkspaceSheet?) -> Bool {
        editorModeUnavailable(from: expectedSheet) == nil
    }

    func editorModeUnavailable(from expectedSheet: WorkspaceSheet? = nil, closingStructureCollection: Bool = false) -> String? {
        if application.resourcesChanging { return "Wait for textures and models to finish updating" }
        if commandContext == .jigsaw { return "Jigsaw is view only" }
        if !closingStructureCollection, let restriction = workshop.documentCommandRestriction { return restriction }
        guard canNavigateWorkspace, let editing, !editing.retired else { return "Open an active world or structure first" }
        if sheet != expectedSheet { return "Close the current dialog before changing editor mode" }
        return editing.busy || editing.fileBusy ? "Wait for the current edit or file operation to finish" : nil
    }

    func choosePointerTool(_ tool: PointerTool) {
        guard canChangeEditorMode, let editing else { return }
        defer { toolControlsShown = true }
        revealSidePanels()
        if case .scene = destination, !workshop.capturingIsolation, selectedPointerTool == tool {
            startSelecting()
            return
        }
        endEditorMode()
        editing.choosePointerTool(tool, keepingSelection: isLocalWorkspace)
        showScene(tool: tool)
        startSelecting()
    }

    func endEditorMode() {
        workshop.cancelIsolationCapture()
        application.jigsaw.shown = workshop.isJigsawRoom
        if !isIsolatedWorkspace, editing?.isolation != nil { showWorld() }
        palettePlacement.cancel()
        freezePointerInput()
        _ = cancelGhost()
        editing?.selectionModel.pickingCorner = nil
    }

    func showScene(tool: PointerTool? = nil, preservingPreview: Bool = false) { showWorkspace(.scene, tool: tool, preservingPreview: preservingPreview) }

    var canNavigateWorkspace: Bool {
        !closing && !exit.busy && !exit.confirmationShown && !application.resourcesChanging && displayedOpeningStage == nil && renderer != nil
    }
    var acceptsSceneInput: Bool { canNavigateWorkspace && sheet == nil && showsScene }

    func chooseSceneLook(_ looking: Bool) {
        guard acceptsSceneInput else { return }
        if looking { startLooking() } else { startSelecting() }
    }

    func escapeWorkspace() {
        if editing == nil, toolWorkspace == .wiki, sheet == nil {
            if !wiki.goBack() { showScene() }
            return
        }
        if commandContext == .jigsaw {
            guard sheet == nil else { return }
            let workspace = application.jigsaw
            if applicationRoot.jigsawSettingsShown, !workspace.browsingMinecraftExamples, workspace.importChoices.isEmpty {
                applicationRoot.jigsawSettingsShown = false
            } else if workspace.busy || application.jigsawCommandBusy {
                workspace.cancel()
                application.jigsawCommandTask?.cancel()
            } else if !workspace.importChoices.isEmpty {
                workspace.cancelImportChoice()
            } else if workspace.browsingMinecraftExamples {
                workspace.stopBrowsingMinecraftExamples()
            } else {
                workspace.clearSelection()
            }
            return
        }
        guard sheet == nil, renderer != nil else { return }
        if toolWorkspace == .bounds, editing?.structureBoundsEditor.draft != nil {
            editing?.structureBoundsEditor.cancel()
            return
        }
        if editing?.cancelActiveStroke() == true {
            invalidateSceneInput()
            return
        }
        if currentSelectionActions != nil {
            closeSelectionActions()
            return
        }
        if toolWorkspace == .history {
            if editing?.closeHistoryInspection() != true { closeTools() }
            return
        }
        if replacementShown {
            replacementShown = false
            return
        }
        if pasteOptionsShown {
            pasteOptionsShown = false
            return
        }
        if editing?.closeHistoryInspection() == true { return }
        if selectionInspectorPage != .model {
            closeSelectionInspector()
            return
        }
        if templateFieldsShown {
            if individual.cancelNewIsolatePlacement() { return }
            templateFieldsShown = false
            individual.cancel()
            return
        }
        if case .atlas = destination {
            closeAtlas()
            return
        }
        if workshop.capturingIsolation {
            workshop.cancelIsolationCapture()
            return
        }
        if lightingShown {
            lightingShown = false
            return
        }
        if palettePlacement.running {
            palettePlacement.cancel()
            return
        }
        if let context = activeDataContext, context.target != .player, let editing,
            context.draft(in: editing)?.isDirty == true || editing.preview != nil || context.offersBatchNBT && editing.objectModel.hasBatchNBTInput
        {
            rejectDataEditorChanges(context)
            return
        }
        if dataEditor != nil,
            editing?.preview != nil || editing?.isStamping == true || editing?.brushModel.strokeActive == true || entityTransform.hasPlayerPreview
        {
            if cancelGhost() { return }
        }
        switch destination {
        case .data: closeDataEditor()
        case .tools(.wiki): if !wiki.goBack() { closeTools() }
        case .tools: closeTools()
        case .map: toggleMap()
        case .atlas: closeAtlas()
        case .scene:
            if cancelGhost() { return }
            if selectedPointerTool != .select {
                if isIsolatedWorkspace { chooseIsolateTool(.select) } else { choosePointerTool(.select) }
                return
            }
            if editing?.focusRegion() == true { return }
            if hasSelection {
                clearSelection()
                return
            }
            if !isLocalWorkspace, editing?.isolation != nil {
                showWorld()
                return
            }
            entityDrag.cancel()
            if input.prefersLook { exit.request() } else { startLooking() }
        }
    }

    @discardableResult func returnToParentWorkspace() -> Bool {
        if workshop.collectionShown {
            workshop.collectionShown = false
            return true
        }
        if editing?.isolation != nil {
            showWorld()
            return true
        }
        switch destination {
        case .scene: return false
        case .data: closeDataEditor()
        case .tools: closeTools()
        case .map: toggleMap()
        case .atlas: closeAtlas()
        }
        return true
    }

    func openTemplateFields() {
        guard canChangeEditorMode else { return }
        cancelDataPreview()
        editing?.cancel()
        editing?.resetBlockInspection()
        players.cancelFieldInput()
        if let context = activeDataContext, let editing {
            if context.target == .entities {
                editing.inspectEntities(reload: true)
            } else if context.target == .block, !context.bulkBlocks {
                editing.inspectBlock(reload: true)
            }
        }
        for owner in application.documentSessions where owner !== self { owner.templateFieldsShown = false }
        releaseInput(preservingPreview: true)
        templateFieldsShown = true
    }
}
