import Analysis
import DataEditing
import Foundation
import Meshing
import Voxel
import WorldModel

package struct VirtualStructure: Sendable {
    package let id = UUID()
    package let value: BlockClipboard
    package let name: String
    package let origin: BlockPosition?
    package init(value: BlockClipboard, name: String, origin: BlockPosition?) {
        self.value = value
        self.name = name
        self.origin = origin
    }
}

extension EditingSession {
    package func showVirtual(_ value: BlockClipboard, name: String, origin: BlockPosition? = nil) {
        replacePreview(nil, accepting: nil)
        retainClipboard(value, origin: origin)
        virtualStructure = VirtualStructure(value: value, name: name, origin: origin)
        projections.showVirtual(value)
    }

    package func removeGround() {
        guard !busy, preview == nil else { return }
        let thickness = groundModel.groundWallThickness
        let guide = exportMaterials?.guide
        let keep = groundModel.groundKeep
        let remove = groundModel.groundRemove
        prepareTarget("Separating building from ground") { source, origin, check in
            try GroundSeparation.build(source, guide: guide, wallThickness: thickness, keep: keep, remove: remove, origin: origin, check: check)
        } receive: { result, target in
            self.showVirtual(result.value, name: target.name, origin: target.origin)
            self.statusModel.message =
                "Virtual copy: \(result.removed.formatted()) landscape blocks removed; \(result.preservedTerrain.formatted()) protected or isolated natural blocks kept. Inspect the result before placing it. The source world is unchanged."
        }
    }
}
