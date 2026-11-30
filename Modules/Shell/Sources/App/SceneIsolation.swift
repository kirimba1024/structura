import Editing
import Voxel
import WorldModel

extension DocumentSession {
    static let isolateSelectionTitle = "Isolate"
    static let isolateSelectionDetail = "Edit this selection in a separate workspace. Your source document stays open."

    var sceneEnvironment: WorldEnvironment? { worldEnvironment }
    var sceneDimension: String { dimensionID }
    var canOrbitScene: Bool { sceneBounds != nil || editing?.isolation != nil }
    var canIsolateSelection: Bool { isolateSelectionUnavailable == nil }
    var roomSwitchUnavailable: String? {
        if closing || exit.busy || exit.confirmationShown || application.resourcesChanging || sheet != nil || displayedOpeningStage != nil
            || workshop.preparingEditor || workshop.busy || workshop.collectionShown || application.jigsawCommandBusy || application.jigsaw.busy
        {
            return "Finish the current operation or dialog before switching workspaces"
        }
        if editing?.busy == true || editing?.fileBusy == true { return "Wait for the current edit to finish" }
        return nil
    }

    func showWorldWorkspace() {
        guard roomSwitchUnavailable == nil else { return }
        let root = applicationRoot
        guard root.openedWorld != nil else {
            root.chooseWorld()
            return
        }
        if workshop.active {
            releaseInput(preservingPreview: true)
            workshop.resume(root, preservingWorkspace: true)
        } else if root.editing?.isolation != nil {
            root.showWorld()
        }
    }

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
        if editing.inspectedHistoryEntry != nil { return "Close the operation preview before isolating the selection" }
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
        cancelFraming()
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
        guard !isIsolatedWorkspace, roomSwitchUnavailable == nil else { return }
        if let room = applicationRoot.isolatedDocument, !room.closing {
            guard room.canNavigateWorkspace else { return }
            releaseInput(preservingPreview: true)
            workshop.resume(room, preservingWorkspace: true)
        } else {
            workshop.createEmptyIsolation(from: self)
        }
    }

    func chooseIsolateTool(_ tool: PointerTool) {
        guard isIsolatedWorkspace else { return }
        choosePointerTool(tool)
    }

    var canSelectWholeStructure: Bool {
        guard canChangeEditorMode, showsScene, let editing, editing.documentBounds != nil else { return false }
        return editing.preview == nil && !editing.brushModel.strokeActive && !editing.placement.drawingStructureStroke
            && editing.structureBoundsEditor.draft == nil && !entityTransform.hasPlayerPreview
    }

    func selectWholeStructure() {
        guard canSelectWholeStructure, let editing else { return }
        if destination == .scene, selectedPointerTool == .select {
            startSelecting()
        } else {
            choosePointerTool(.select)
        }
        scenePlayer.clear()
        editing.selectDocument()
    }

    func leaveIsolatedWorkspaceForMainMode() -> DocumentSession? {
        guard canNavigateWorkspace else { return nil }
        if workshop.isJigsawRoom { return workshop.returnToDocument() }
        guard canChangeEditorMode, isIsolatedWorkspace, workshop.activeEditor === self else { return nil }
        return workshop.returnToDocument()
    }
}
