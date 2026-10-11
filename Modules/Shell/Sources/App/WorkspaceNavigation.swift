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
        case .studySelection: session.openTools(.structure)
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
    func choosePointerTool(_ tool: PointerTool) {
        guard canNavigateWorkspace,let editing,!editing.busy,!editing.fileBusy,editing.preview == nil,!editing.brushModel.strokeActive else { return }
        editing.choosePointerTool(tool)
        showWorkspace(.scene)
        startSelecting()
    }

    var canNavigateWorkspace: Bool { !closing && !exit.busy && openingStage == nil && sheet != .exit && editing != nil }
    var acceptsSceneInput: Bool { canNavigateWorkspace && sheet == nil && !maps.shown && dataEditor == nil && toolWorkspace == nil }

    func escapeWorkspace(at time: TimeInterval) {
        guard sheet == nil else { return }
        if cancelGhost() { return }
        if dataEditor != nil { closeDataEditor() }
        else if toolWorkspace != nil { closeTools() }
        else if maps.shown { toggleMap() }
        else if hasSelection {
            clearSelection()
            input.lastEscape = nil
        }
        else {
            entityDrag.cancel()
            if input.escape(at: time) { exit.request() }
            else { startLooking() }
        }
    }

    func showWorkspace(_ destination: WorkspaceDestination) {
        guard canNavigateWorkspace else { return }
        if toolWorkspace == .individual {
            individual.cancel()
            if let player = scenePlayer.entity,scenePlayer.selected != nil { editing?.projections.showEntity(player) }
            else { editing?.projections.update(editing?.selectionRequest) }
        }
        playerData.cancel()
        releaseInput()
        sheet = nil
        dataEditor = nil
        toolWorkspace = nil
        maps.cancelPicking()
        maps.shown = false
        maps.returnToScene()
        switch destination {
        case .scene:
            updateMap()
            focusScene?()
        case .map(let projection):
            maps.update(position: camera.position,sideVisible: false)
            maps.shown = true
            maps.focus(projection)
        case .tools(let section): toolWorkspace = section
        case .data(let context): dataEditor = context
        }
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
