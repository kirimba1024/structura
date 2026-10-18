import Meshing
import WorldModel
import Foundation

extension DocumentSession {
    var sceneEnvironment: WorldEnvironment? { worldEnvironment ?? inheritedEnvironment }
    var sceneDimension: String { dimensionID.isEmpty ? inheritedDimension ?? "" : dimensionID }
    var canOrbitScene: Bool { editing?.structure != nil || editing?.isolation != nil }

    func showWorld() {
        editing?.isolation = nil
        if isWorkshop,workshop.activeEditor === self { workshop.returnToDocument(); return }
        if !showsScene { showWorkspace(.scene) } else { focusScene?() }
    }

    func isolateSelection() {
        if editing?.isolation != nil { showWorld(); return }
        guard let editing,!editing.busy,editing.preview == nil else { return }
        guard let request = editing.regionRequest else { return }
        _ = editing.focusRegion()
        showWorkspace(.scene)
        editing.isolation = request.selection
        editing.brushModel.planeY = request.selection.lower.y
        frameSelection()
        startSelecting()
    }
}
