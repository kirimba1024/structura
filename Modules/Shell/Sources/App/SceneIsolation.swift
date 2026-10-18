import Meshing
import Voxel
import Formats
import WorldModel
import Foundation

extension DocumentSession {
    var sceneEnvironment: WorldEnvironment? { worldEnvironment ?? inheritedEnvironment }
    var sceneDimension: String { dimensionID.isEmpty ? inheritedDimension ?? "" : dimensionID }
    var canOrbitScene: Bool { editing?.structure != nil || editing?.isolation != nil }
    var canIsolateSelection: Bool {
        guard let editing,!editing.busy,editing.preview == nil else { return false }
        return editing.regionRequest != nil || editing.selectedEntity != nil || scenePlayer.entity != nil || editing.isolation != nil
    }

    func showWorld() {
        framing.cancel(); framingMessage = nil
        _ = cancelGhost()
        palettePlacement.cancel()
        editing?.isolation = nil
        workspaceEscapeAt = nil
        if isWorkshop,workshop.activeEditor === self { workshop.returnToDocument(); return }
        if !showsScene { showWorkspace(.scene) } else { focusScene?() }
    }

    func isolateSelection(toggle: Bool = true) {
        if toggle,editing?.isolation != nil { showWorld(); return }
        guard let editing,!editing.busy,editing.preview == nil else { return }
        let entity = scenePlayer.selected == nil ? editing.selectedEntity : scenePlayer.entity
        let bounds: BlockSelection
        let shape = scenePlayer.selected == nil ? editing.sceneEntityShape : scenePlayer.selectedShape
        if let entity,let box = shape.map({ (lower: $0.lower,upper: $0.upper) }) ?? EntityBounds.box(entity),let lower = try? BlockPosition.containing(box.lower),let upper = try? BlockPosition.containing(box.upper-SIMD3(repeating: 0.001)),let origin = try? BlockPosition.containing(entity.position) {
            bounds = BlockSelection(lower,upper).union(BlockSelection(origin,origin))
        } else if let request = editing.regionRequest { bounds = request.selection }
        else { return }
        if entity == nil { _ = editing.focusRegion() }
        showWorkspace(.scene)
        editing.isolationEntity = entity
        editing.isolation = bounds
        editing.brushModel.planeY = bounds.lower.y
        frameSelection()
        startSelecting()
    }
}
