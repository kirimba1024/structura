import Voxel
import Meshing
import MapsCore
import Foundation

enum WorkspaceCommand: CaseIterable,Hashable {
    case findObjects,players,diagnostics,editData,editEntities,studySelection,individual,structure

    var title: String {
        switch self {
        case .findObjects: "Find objects…"
        case .players: "Players…"
        case .diagnostics: "Inspect crash report…"
        case .editData: "Edit selected data…"
        case .editEntities: "Edit entities in selection…"
        case .studySelection: "Study selection…"
        case .individual: "Individual (I)"
        case .structure: "Structure (U)"
        }
    }

    @MainActor func enabled(in session: DocumentSession) -> Bool {
        guard session.canNavigateWorkspace,let editing = session.editing else { return false }
        switch self {
        case .findObjects,.diagnostics,.structure: return true
        case .individual: return !editing.busy && !editing.fileBusy && editing.preview == nil && !editing.brushModel.strokeActive && !session.entityTransform.hasPlayerPreview
        case .players: return session.players.world != nil
        case .studySelection:
            return editing.selection != nil || editing.virtualStructure != nil || session.scenePlayer.selected != nil
        case .editData,.editEntities:
            guard !editing.busy,!editing.fileBusy,editing.preview == nil,editing.virtualStructure == nil,
                  !editing.brushModel.strokeActive,!session.entityTransform.hasPlayerPreview else { return false }
            if editing.selection != nil { return true }
            return self == .editData && session.scenePlayer.selected != nil && !session.players.busy
        }
    }

    @MainActor func perform(in session: DocumentSession) {
        guard enabled(in: session) else { return }
        switch self {
        case .findObjects: session.openTools(.objects)
        case .players: session.releaseInput(); session.sheet = .players
        case .diagnostics: session.openTools(.diagnostics)
        case .studySelection:
            if session.editing?.regionRequest != nil { session.isolateSelection() }
            else if session.hasIndividualSelection { session.openIndividual() }
            else { session.openTools(.structure) }
        case .individual: session.openIndividual()
        case .structure: session.openStructure()
        case .editEntities: session.openDataEditor(entities: true)
        case .editData:
            if session.editing?.selection == nil,session.scenePlayer.selected != nil { session.editSelectedPlayer() }
            else { session.openDataEditor() }
        }
    }
}

enum WorkspaceDestination {
    case scene,map(MapProjection?),tools(ToolSection),data(DataEditorContext)
}

extension DocumentSession {
    var showsScene: Bool { if case .scene = destination { true } else { false } }
    var dataEditor: DataEditorContext? { if case .data(let context) = destination { context } else { nil } }
    var toolWorkspace: ToolSection? { if case .tools(let section) = destination { section } else { nil } }

    func choosePointerTool(_ tool: PointerTool) {
        guard canNavigateWorkspace,let editing,!editing.busy,!editing.fileBusy,editing.preview == nil,!editing.brushModel.strokeActive else { return }
        paintCatalogShown = tool == .paint
        editing.choosePointerTool(tool)
        showWorkspace(.scene)
        startSelecting()
    }

    var canNavigateWorkspace: Bool { !closing && !exit.busy && openingStage == nil && sheet != .exit && editing != nil }
    var acceptsSceneInput: Bool { canNavigateWorkspace && sheet == nil && !paletteShown && showsScene }

    func showPlacementInScene() {
        guard let editing,editing.preview?.isPlacement == true || editing.isStamping else { return }
        let follows = editing.placement.followsCursor
        if !showsScene { showWorkspace(.scene); editing.placement.followsCursor = follows }
        startSelecting()
    }

    func chooseSceneLook(_ looking: Bool) {
        guard acceptsSceneInput else { return }
        if looking { startLooking() } else { startSelecting() }
    }

    func escapeWorkspace(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard sheet == nil,editing != nil else { return }
        if paletteShown { paletteShown = false; workspaceEscapeAt = nil; return }
        if palettePlacement.running { palettePlacement.cancel(); workspaceEscapeAt = nil; return }
        if cancelGhost() { workspaceEscapeAt = nil; return }
        if paintCatalogShown || editing?.brushModel.pointerTool != .select {
            choosePointerTool(.select); paintCatalogShown = false; workspaceEscapeAt = nil; return
        }
        switch destination {
        case .data: workspaceEscapeAt = nil; closeDataEditor()
        case .tools: workspaceEscapeAt = nil; closeTools()
        case .map: workspaceEscapeAt = nil; toggleMap()
        case .scene:
            if editing?.focusRegion() == true { workspaceEscapeAt = nil; return }
            if editing?.isolation != nil { editing?.isolation = nil; workspaceEscapeAt = nil; return }
            if hasSelection { workspaceEscapeAt = nil; clearSelection(); return }
            entityDrag.cancel()
            if let previous = workspaceEscapeAt,time >= previous,time-previous <= 0.6 {
                workspaceEscapeAt = nil
                if isWorkshop,workshop.activeEditor === self { workshop.returnToDocument() }
                else { exit.request() }
            } else {
                startLooking()
                workspaceEscapeAt = time
            }
        }
    }

    @discardableResult func returnToParentWorkspace() -> Bool {
        workspaceEscapeAt = nil
        if workshop.activeEditor != nil { workshop.returnToDocument(); return true }
        switch destination {
        case .scene: return false
        case .data: closeDataEditor()
        case .tools: closeTools()
        case .map: toggleMap()
        }
        return true
    }

    var hasIndividualSelection: Bool {
        scenePlayer.selected != nil || editing?.virtualStructure == nil && (editing?.selectedEntity != nil || editing?.selection?.volume == 1)
    }

    func openIndividual(useSelection: Bool = true) {
        guard WorkspaceCommand.individual.enabled(in: self) else { return }
        if toolWorkspace == .individual { showWorkspace(.scene); return }
        showWorkspace(.tools(.individual))
        if useSelection,hasIndividualSelection { individual.inspect(in: self) }
        else { individual.browse(in: self) }
    }

    func openStructure() {
        guard WorkspaceCommand.structure.enabled(in: self) else { return }
        let root = applicationRoot
        if editing?.structure != nil { showWorkspace(.scene) }
        else if let child = root.workshop.editor {
            showWorkspace(.scene)
            root.workshop.active = true
            child.showWorkspace(.scene)
            child.focusScene?()
        } else { showWorkspace(.tools(.structures)) }
    }
}
