import Voxel
import Meshing
import WorldModel
import Foundation

struct VirtualStructure: Sendable {
    let id = UUID()
    let value: BlockClipboard
    let name: String
    let origin: BlockPosition?
}

extension EditingSession {
    func showVirtual(_ value: BlockClipboard,name: String,origin: BlockPosition? = nil) {
        preview = nil
        retainClipboard(value)
        virtualStructure = VirtualStructure(value: value,name: name,origin: origin)
        projections.showVirtual(value)
    }

    func removeGround() {
        guard !busy,preview == nil else { return }
        let thickness = groundModel.groundWallThickness,guide = exportMaterials?.guide
        let keep = groundModel.groundKeep,remove = groundModel.groundRemove
        prepareTarget("Separating building from ground") { source,origin,check in
            try GroundSeparation.build(source,guide: guide,wallThickness: thickness,keep: keep,remove: remove,origin: origin,check: check)
        } receive: { result,target in
            self.showVirtual(result.value,name: target.name,origin: target.origin)
            self.statusModel.message = "Virtual copy: \(result.removed.formatted()) landscape blocks removed; \(result.preservedTerrain.formatted()) protected or isolated natural blocks kept. Inspect the result before placing it. The source world is unchanged."
        }
    }
}
