import Foundation

enum WorkspaceCommand: CaseIterable,Hashable {
    case findObjects,players,diagnostics,editData,editEntities,studySelection

    var title: String {
        switch self {
        case .findObjects: "Find objects…"
        case .players: "Players…"
        case .diagnostics: "Inspect crash report…"
        case .editData: "Edit selected data…"
        case .editEntities: "Edit entities in selection…"
        case .studySelection: "Study selection…"
        }
    }

    @MainActor func enabled(in session: EditorSession) -> Bool {
        guard session.canNavigateWorkspace,let editing = session.editing else { return false }
        switch self {
        case .findObjects,.diagnostics: return true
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

    @MainActor func perform(in session: EditorSession) {
        guard enabled(in: session) else { return }
        switch self {
        case .findObjects: session.openTools(.objects)
        case .players: session.releaseInput(); session.sheet = .players
        case .diagnostics: session.openTools(.diagnostics)
        case .studySelection: session.openTools(.structure)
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

extension EditorSession {
    var canNavigateWorkspace: Bool { !closing && !exitBusy && openingStage == nil && sheet != .exit && editing != nil }

    func showWorkspace(_ destination: WorkspaceDestination) {
        guard canNavigateWorkspace else { return }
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
}
