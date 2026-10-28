import WorldModel

extension DocumentSession {
    var sceneEnvironment: WorldEnvironment? { worldEnvironment ?? inheritedEnvironment }
    var sceneDimension: String { dimensionID.isEmpty ? inheritedDimension ?? "" : dimensionID }
    var canOrbitScene: Bool { editing?.structure != nil || editing?.isolation != nil }
    var canIsolateSelection: Bool { isolateSelectionUnavailable == nil }
    var isolateSelectionUnavailable: String? {
        guard let editing else { return "Open a document first" }
        if !canNavigateWorkspace || sheet != nil { return "Close the current dialog before changing editor mode" }
        if editing.busy || editing.fileBusy || workshop.busy { return "Wait for the current operation to finish" }
        if editing.preview != nil || editing.brushModel.strokeActive { return "Finish or cancel the current edit first" }
        if scenePlayer.selected != nil { return "Saved players are profiles. Use Individual to inspect this player." }
        return editing.selectionRequest != nil || editing.virtualStructure != nil ? nil : "Select an object or region first"
    }

    func showWorld() {
        modelStudyShown = false
        framing.cancel(); framingMessage = nil
        _ = cancelGhost()
        palettePlacement.cancel()
        let wasIsolated = editing?.isolation != nil
        editing?.isolation = nil
        if isWorkshop,!wasIsolated,workshop.activeEditor === self { workshop.returnToDocument(); return }
        if !showsScene { showScene() } else { focusScene?() }
    }

    func isolateSelection(expanded: Bool = false) {
        guard canIsolateSelection,let editing else { return }
        if editorMode == .isolate { return }
        if editing.virtualStructure != nil { openModelStudy(); return }
        guard let request = editing.selectionRequest else { return }
        if isolationCamera == nil { isolationCamera = camera }
        choosePointerTool(.select)
        showScene()
        editing.isolationEntity = request.entity
        editing.isolation = request.selection
        startSelecting()
        frameSelection()
        if expanded { openModelStudy() }
    }
}
