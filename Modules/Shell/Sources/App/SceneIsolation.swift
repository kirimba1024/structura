import WorldModel

extension DocumentSession {
    var sceneEnvironment: WorldEnvironment? { worldEnvironment ?? inheritedEnvironment }
    var sceneDimension: String { dimensionID.isEmpty ? inheritedDimension ?? "" : dimensionID }
    var canOrbitScene: Bool { editing?.structure != nil || editing?.isolation != nil }
    var canIsolateSelection: Bool { isolateSelectionUnavailable == nil }
    var isolateSelectionUnavailable: String? {
        if isWorkshop { return nil }
        guard let editing else { return "Open a document first" }
        if editing.busy || editing.fileBusy || workshop.busy { return "Wait for the current operation to finish" }
        if editing.preview != nil || editing.brushModel.strokeActive { return "Finish or cancel the current edit first" }
        if scenePlayer.selected != nil { return "Saved players are profiles. Use Individual to inspect this player." }
        return editing.selectionRequest != nil || editing.virtualStructure != nil ? nil : "Select an object or region first"
    }

    func showWorld() {
        framing.cancel(); framingMessage = nil
        _ = cancelGhost()
        palettePlacement.cancel()
        editing?.isolation = nil
        if isWorkshop,workshop.activeEditor === self { workshop.returnToDocument(); return }
        if !showsScene { showScene() } else { focusScene?() }
    }

    func isolateSelection(expanded: Bool = false) {
        if isWorkshop {
            if expanded { openModelStudy() } else { showScene(); frameSelection() }
            return
        }
        guard canIsolateSelection else { return }
        workshop.editSelected(isolated: true,expanded: expanded)
    }
}
