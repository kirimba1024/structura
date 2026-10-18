import Meshing
import WorldModel
import Foundation

extension DocumentSession {
    var sceneEnvironment: WorldEnvironment? { worldEnvironment ?? inheritedEnvironment }
    var sceneDimension: String { dimensionID.isEmpty ? inheritedDimension ?? "" : dimensionID }
    var canOrbitScene: Bool { editing?.structure != nil || editing?.isolation != nil }

    func isolateSelection() {
        guard let editing,!editing.busy,editing.preview == nil else { return }
        if editing.isolation != nil { editing.isolation = nil; return }
        guard let request = editing.regionRequest else { return }
        _ = editing.focusRegion()
        showWorkspace(.scene)
        editing.isolation = request.selection
        editing.brushModel.planeY = request.selection.lower.y
        frameSelection()
        startSelecting()
    }
}
