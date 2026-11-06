import Editing
import Foundation
import MapsCore
import Meshing
import Voxel

enum WorkspaceCommand: CaseIterable, Hashable {
    case findObjects, players, diagnostics, editData, editEntities, studySelection, individual, structure

    var title: String {
        switch self {
        case .findObjects: "Find objects…"
        case .players: "Players…"
        case .diagnostics: "Inspect crash report…"
        case .editData: "Edit selected data · I"
        case .editEntities: "Edit entities in selection…"
        case .studySelection: "Study selection…"
        case .individual: "Edit selected object · I"
        case .structure: "Isolate · U"
        }
    }

    var hint: String {
        switch self {
        case .findObjects: "Search\nFind blocks, entities and saved players by name, ID or UUID, then go to a result."
        case .players:
            "Saved players\nChoose a saved player profile to inspect its position, inventory and equipment. Players are separate from placeable entities."
        case .diagnostics: "Inspect crash report\nRead a Minecraft crash report to locate and inspect the affected world data."
        case .editData:
            "Edit selected data\nEdit the selected entity or player. For blocks, this opens the block at corner A; it does not edit every block in a region."
        case .editEntities:
            "Edit entities in selection\nEdit all saved entities inside the selected region, including dropped items and effects. Terrain blocks stay unchanged."
        case .studySelection: "Study selection\nInspect the selected object or region without changing its saved contents."
        case .individual: "Edit selected object · I\nOpen Properties, Inventory and NBT for this selected block, entity or saved player in Select."
        case .structure: "Isolate · U\nOpen your independent room for building, opening and saving structures. Other pending work stays in its document."
        }
    }

    @MainActor func enabled(in session: DocumentSession) -> Bool { disabledReason(in: session) == nil }

    @MainActor func disabledReason(in session: DocumentSession) -> String? {
        if let restriction = session.workshop.documentCommandRestriction { return restriction }
        guard session.canNavigateWorkspace, let editing = session.editing else { return "Open an active world or structure first" }
        switch self {
        case .diagnostics: return nil
        case .structure: return session.isolateWorkspaceUnavailable
        case .findObjects:
            if session.sheet != nil { return "Close the current dialog before changing editor mode" }
            if editing.busy || editing.fileBusy { return "Wait for the current edit or file operation to finish" }
            return nil
        case .players: return session.players.world == nil ? "Saved player profiles are available in world documents" : nil
        case .studySelection:
            return editing.selection != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil ? nil : "Select an object or region first"
        case .individual, .editData, .editEntities:
            if session.commandContext == .jigsawProject { return "Open a structure part to edit its objects" }
            if editing.busy || editing.fileBusy { return "Wait for the current edit or file operation to finish" }
            if editing.preview != nil || session.entityTransform.hasPlayerPreview { return "Apply or cancel the current preview first" }
            if editing.brushModel.strokeActive { return "Finish or cancel the brush stroke first" }
            if self == .individual, !session.hasIndividualSelection { return "Select one block, entity or saved player first" }
            if editing.virtualStructure != nil { return "Place the virtual structure before editing its saved data" }
            if editing.selection != nil { return nil }
            if self != .editEntities, session.scenePlayer.selected != nil {
                return session.players.busy ? "Wait for the player profile to finish loading" : nil
            }
            return "Select an object or region first"
        }
    }

    @MainActor func perform(in session: DocumentSession) {
        guard enabled(in: session) else { return }
        switch self {
        case .findObjects: session.openSearch()
        case .players:
            session.releaseInput()
            session.sheet = .players
        case .diagnostics: session.openTools(.diagnostics)
        case .studySelection:
            if session.editing?.regionRequest != nil {
                session.isolateSelection(expanded: true)
            } else if session.hasIndividualSelection {
                session.openIndividual()
            } else {
                session.isolateSelection(expanded: true)
            }
        case .individual: session.openIndividual()
        case .structure: session.showIsolate()
        case .editEntities: session.openDataEditor(entities: true)
        case .editData:
            if session.editing?.selection == nil, session.scenePlayer.selected != nil { session.editSelectedPlayer() } else { session.openDataEditor() }
        }
    }
}

enum WorkspaceDestination {
    case scene
    case map(MapProjection?)
    case atlas
    case tools(ToolSection)
    case data(DataEditorContext)
}

enum WorkspaceCommandContext: Equatable {
    case document, jigsawProject, jigsawPart
}

enum WorkspaceEditorMode { case select, paint, terrain, erase, search, isolate, jigsaw, wiki }

extension DocumentSession {
    var commandContext: WorkspaceCommandContext {
        guard workshop.isJigsawRoom else { return .document }
        return editsJigsawPart ? .jigsawPart : .jigsawProject
    }

    var showsScene: Bool {
        guard workshop.documentCommandRestriction == nil else { return false }
        if workshop.isJigsawRoom, workshop.activeEditor == nil { return false }
        switch destination {
        case .scene, .tools(.wiki), .tools(.search): return !modelStudyShown
        default: return false
        }
    }
    var dataEditor: DataEditorContext? { if case .data(let context) = destination { context } else { nil } }
    var toolWorkspace: ToolSection? { if case .tools(let section) = destination { section } else { nil } }

    var editorMode: WorkspaceEditorMode? {
        if workshop.isJigsawRoom, workshop.activeEditor == nil { return .jigsaw }
        if case .scene = destination {
            if application.jigsaw.shown { return .jigsaw }
            if isIsolatedWorkspace || editing?.isolation != nil || modelStudyShown { return .isolate }
        }
        if case .scene = destination, let editing {
            return switch editing.brushModel.pointerTool {
            case .select: .select
            case .paint: editing.usesTerrainBrush ? .terrain : .paint
            case .erase: .erase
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
        if commandContext == .jigsawProject { return "Open a structure part to explore its scene" }
        return workshop.documentCommandRestriction
    }

    func chooseFly() {
        guard flyUnavailable == nil else { return }
        if !showsScene || toolWorkspace != nil {
            modelStudyShown = false
            showScene(preservingPreview: true)
        }
        startLooking()
    }

    var paintCatalogShown: Bool { showsScene && selectedPointerTool == .paint && editing?.usesTerrainBrush == false }
    var canPickScene: Bool { showsScene && commandContext != .jigsawProject && selectedPointerTool == .select }
    var canBrushScene: Bool {
        showsScene && commandContext != .jigsawProject
            && (selectedPointerTool == .erase
                || selectedPointerTool == .paint && (editing?.isolation != nil || editing?.usesTerrainBrush == true || paletteTab == .blocks))
            && palettePrompt == nil && !palettePlacement.running && editing?.preparingFile == false && editing?.isStamping == false
            && editing?.preview?.isPlacement != true
    }
    var canManipulateScene: Bool {
        showsScene && palettePrompt == nil && (canPickScene || selectedPointerTool == .paint && editing?.preview?.isPlacement == true)
            && editing?.isStamping == false
    }
    var canChangeEditorMode: Bool {
        canNavigateWorkspace && workshop.documentCommandRestriction == nil && sheet == nil && editing?.busy == false && editing?.fileBusy == false
    }

    func choosePointerTool(_ tool: PointerTool, terrain: Bool = false) {
        guard canChangeEditorMode, let editing else { return }
        if commandContext == .jigsawProject { return }
        if editsJigsawPart { application.jigsaw.graphExpanded = false }
        revealSidePanels()
        if case .scene = destination, !workshop.capturingIsolation, selectedPointerTool == tool, tool != .paint || editing.usesTerrainBrush == terrain {
            startSelecting()
            return
        }
        if isFlying {
            editing.choosePointerTool(tool, terrain: terrain, keepingSelection: true, keepingPreview: true)
            showScene(tool: tool, preservingPreview: true)
            startSelecting()
            return
        }
        endEditorMode()
        editing.choosePointerTool(tool, terrain: terrain, keepingSelection: isLocalWorkspace)
        showScene(tool: tool)
        startSelecting()
    }

    func endEditorMode() {
        workshop.cancelIsolationCapture()
        application.jigsaw.shown = commandContext == .jigsawPart
        if !isIsolatedWorkspace, editing?.isolation != nil || modelStudyShown { showWorld() }
        palettePlacement.cancel()
        freezePointerInput()
        _ = cancelGhost()
        editing?.selectionModel.pickingCorner = nil
    }

    func showScene(tool: PointerTool? = nil, preservingPreview: Bool = false) { showWorkspace(.scene, tool: tool, preservingPreview: preservingPreview) }

    var canNavigateWorkspace: Bool { !closing && !exit.busy && openingStage == nil && sheet != .exit && editing != nil }
    var acceptsSceneInput: Bool { canNavigateWorkspace && sheet == nil && showsScene }

    func chooseSceneLook(_ looking: Bool) {
        guard acceptsSceneInput else { return }
        if looking { startLooking() } else { startSelecting() }
    }

    func escapeWorkspace() {
        guard sheet == nil, editing != nil else { return }
        if editing?.closeHistoryInspection() == true { return }
        if templateFieldsShown {
            templateFieldsShown = false
            individual.cancel()
            return
        }
        if commandContext == .jigsawProject {
            workshop.returnToDocument()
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
            context.draft(in: editing)?.isDirty == true || editing.preview != nil
        {
            rejectDataEditorChanges(context)
            return
        }
        if modelStudyShown, dataEditor == nil {
            modelStudyShown = false
            showWorld()
            return
        }
        if editing?.preview != nil || editing?.isStamping == true || editing?.brushModel.strokeActive == true || entityTransform.hasPlayerPreview {
            if cancelGhost() { return }
        }
        switch destination {
        case .data: closeDataEditor()
        case .tools(.wiki): if !wiki.goBack() { choosePointerTool(.select) }
        case .tools: closeTools()
        case .map: toggleMap()
        case .atlas: closeAtlas()
        case .scene:
            if cancelGhost() { return }
            if selectedPointerTool != .select {
                if editsJigsawPart { chooseJigsawTool(.select) } else if isIsolatedWorkspace { chooseIsolateTool(.select) } else { choosePointerTool(.select) }
                return
            }
            if isLocalWorkspace, workshop.activeEditor === self {
                workshop.returnToDocument()
                return
            }
            if application.jigsaw.shown {
                workshop.returnToDocument()
                return
            }
            if isWorkshop || editing?.isolation != nil {
                showWorld()
                return
            }
            if editing?.focusRegion() == true { return }
            if hasSelection {
                clearSelection()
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
        if workshop.activeEditor != nil {
            workshop.returnToDocument()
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

    var hasIndividualSelection: Bool {
        scenePlayer.selected != nil || editing?.virtualStructure == nil && (editing?.selectedEntity != nil || editing?.selection?.volume == 1)
    }

    func openIndividual(useSelection: Bool = true) {
        if !useSelection {
            openPalette()
            return
        }
        guard WorkspaceCommand.individual.enabled(in: self) else { return }
        choosePointerTool(.select)
        WorkspaceCommand.editData.perform(in: self)
    }

    func openStructure() {
        showIsolate()
    }

    func useSelectedBlockForPainting() {
        guard canChangeEditorMode, let editing, editing.selectedEntity == nil, editing.selection?.volume == 1,
            editing.preview == nil, let state = editing.selectionModel.selectionState
        else { return }
        choosePaletteTab(.blocks)
        editing.chooseMaterial(state.identifier)
        editing.brushModel.placeBlocks = true
        choosePointerTool(.paint)
    }

    func openTemplateFields() {
        guard canChangeEditorMode else { return }
        for owner in application.documentSessions where owner !== self { owner.templateFieldsShown = false }
        releaseInput(preservingPreview: true)
        templateFieldsShown = true
    }
}
