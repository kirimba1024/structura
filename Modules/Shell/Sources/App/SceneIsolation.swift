import Editing
import Voxel
import WorldModel

extension DocumentSession {
    var sceneEnvironment: WorldEnvironment? { worldEnvironment ?? inheritedEnvironment }
    var sceneDimension: String { dimensionID.isEmpty ? inheritedDimension ?? "" : dimensionID }
    var canOrbitScene: Bool { editing?.structure != nil || editing?.isolation != nil }
    var canIsolateSelection: Bool { isolateSelectionUnavailable == nil }
    var isolateSelectionUnavailable: String? {
        guard let editing else { return "Open a document first" }
        if isIsolatedWorkspace { return nil }
        if !canNavigateWorkspace || sheet != nil { return "Close the current dialog before changing editor mode" }
        if editing.busy || editing.fileBusy || workshop.busy || workshop.capturingIsolation { return "Wait for the current operation to finish" }
        if editing.preview != nil || editing.brushModel.strokeActive { return "Finish or cancel the current edit first" }
        if scenePlayer.selected != nil { return "Saved players are profiles. Use Individual to inspect this player." }
        return editing.selectionRequest != nil || editing.virtualStructure != nil ? nil : "Select an object or region first"
    }

    func showWorld() {
        if workshop.isJigsawRoom { workshop.returnToDocument(); return }
        workshop.cancelIsolationCapture()
        modelStudyShown = false
        modelPlayback.select(.still)
        framing.cancel(); framingMessage = nil
        _ = cancelGhost()
        palettePlacement.cancel()
        if isIsolatedWorkspace,workshop.editor === self { workshop.returnToDocument(); return }
        let wasIsolated = editing?.isolation != nil
        editing?.isolation = nil
        if isWorkshop,!wasIsolated,workshop.activeEditor === self { workshop.returnToDocument(); return }
        if !showsScene { showScene() } else { focusScene?() }
    }

    func isolateSelection(expanded: Bool = false) {
        if workshop.isJigsawRoom,let source = leaveIsolatedWorkspaceForMainMode() { source.isolateSelection(expanded: expanded); return }
        guard !isIsolatedWorkspace,canIsolateSelection else { return }
        workshop.captureIsolation(from: self)
    }

    func chooseIsolateTool(_ tool: PointerTool) {
        guard canChangeEditorMode,isIsolatedWorkspace,let editing else { return }
        freezePointerInput()
        _ = cancelGhost()
        editing.choosePointerTool(tool,keepingSelection: true)
        showWorkspace(.scene(tool))
        startSelecting()
    }

    func leaveIsolatedWorkspaceForMainMode() -> DocumentSession? {
        guard canChangeEditorMode else { return nil }
        if workshop.isJigsawRoom { return workshop.returnToDocument() }
        guard isIsolatedWorkspace,workshop.activeEditor === self else { return nil }
        return workshop.returnToDocument()
    }
}
