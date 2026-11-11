import Editing
import Voxel
import WorldModel

extension DocumentSession {
    var sceneEnvironment: WorldEnvironment? { worldEnvironment }
    var sceneDimension: String { dimensionID }
    var canOrbitScene: Bool { editing?.structure != nil || editing?.isolation != nil }
    var canIsolateSelection: Bool { isolateSelectionUnavailable == nil }
    var isolateWorkspaceUnavailable: String? {
        guard editing != nil else { return "Open a document first" }
        if !canChangeEditorMode || workshop.busy || workshop.capturingIsolation { return "Finish the current operation or dialog before opening Isolate" }
        return nil
    }
    var isolateSelectionUnavailable: String? {
        guard let editing else { return "Open a document first" }
        if isIsolatedWorkspace { return "This selection is already in Isolate" }
        if !canNavigateWorkspace || sheet != nil { return "Close the current dialog before changing editor mode" }
        if editing.busy || editing.fileBusy || workshop.busy || workshop.capturingIsolation { return "Wait for the current operation to finish" }
        if editing.brushModel.strokeActive { return "Finish or cancel the brush stroke first" }
        if editing.inspectedHistoryEntry != nil { return "Close the operation preview before copying a selection" }
        if let reason = editing.isolationCopyUnavailable { return reason }
        if scenePlayer.selected != nil { return "Saved players are profiles. Use Player properties or Inventory to inspect this player." }
        return editing.selectionRequest != nil || editing.virtualStructure != nil ? nil : "Select an object or region first"
    }

    func showWorld() {
        if isIsolatedWorkspace, workshop.editor === self {
            workshop.returnToDocument()
            return
        }
        if workshop.isJigsawRoom {
            workshop.returnToDocument()
            return
        }
        workshop.cancelIsolationCapture()
        modelPlayback.select(.still)
        framing.cancel()
        framingMessage = nil
        _ = cancelGhost()
        palettePlacement.cancel()
        let wasIsolated = editing?.isolation != nil
        editing?.isolation = nil
        if isWorkshop, !wasIsolated, workshop.activeEditor === self {
            workshop.returnToDocument()
            return
        }
        if !showsScene { showScene() } else { focusScene?() }
    }

    func isolateSelection() {
        guard !isIsolatedWorkspace, canIsolateSelection else { return }
        workshop.captureIsolation(from: self)
    }

    func showIsolate() {
        guard !isIsolatedWorkspace, isolateWorkspaceUnavailable == nil else { return }
        if let room = applicationRoot.isolatedDocument, !room.closing {
            releaseInput(preservingPreview: true)
            workshop.resumeIsolation(from: self)
        } else {
            workshop.createEmptyIsolation(from: self)
        }
    }

    func chooseIsolateTool(_ tool: PointerTool) {
        guard isIsolatedWorkspace else { return }
        choosePointerTool(tool)
    }

    func leaveIsolatedWorkspaceForMainMode() -> DocumentSession? {
        guard canNavigateWorkspace else { return nil }
        if workshop.isJigsawRoom { return workshop.returnToDocument() }
        guard canChangeEditorMode, isIsolatedWorkspace, workshop.activeEditor === self else { return nil }
        return workshop.returnToDocument()
    }
}
