import Analysis
import PixelUI
import DataEditing
import DataUI
import Diagnostics
import Voxel
import Meshing
import MapsCore
import Formats
import Foundation

extension EditingSession {
    package func removeFoliage() {
        guard !busy,preview == nil,selectedEntity == nil else { return }
        let guide = exportMaterials?.guide,keepCrops = groundModel.keepCrops
        prepareTarget("Removing foliage") { source,_,check in
            try FoliageCleanup.build(source,guide: guide,keepCrops: keepCrops,check: check)
        } receive: { result,target in
            switch target {
            case .virtual:
                self.acceptTarget(result.value,target: target,label: "Remove foliage")
                self.statusModel.message = "Virtual copy · \(result.removed) foliage blocks removed · \(result.protected) protected"
            case .selection:
                guard result.removed > 0 else { self.statusModel.message = "No foliage removed · \(result.protected) protected"; return }
                self.acceptTarget(result.value,target: target,label: "Remove foliage")
                self.statusModel.message = "Remove foliage · \(result.removed) blocks · \(result.protected) protected · Apply or Cancel"
            }
        }
    }

    package func changeGroundLayer(erase: Bool) {
        guard !busy,preview == nil,selectedEntity == nil else { return }
        let minimum = groundModel.layerMinimum,maximum = groundModel.layerMaximum,filter = groundModel.layerFilter,replacement = groundModel.layerReplacement
        let label = erase ? "Erase material layer" : "Replace material layer"
        prepareTarget(label) { source,origin,check in
            try GroundLayer.build(source,origin: origin,minimum: minimum,maximum: maximum,filter: filter,
                replacement: erase ? nil : BlockCatalog.resolve(replacement),check: check)
        } receive: { result,target in
            switch target {
            case .virtual:
                self.acceptTarget(result.value,target: target,label: label)
                self.statusModel.message = "Virtual copy · \(result.changed) blocks changed · \(result.protected) protected"
            case .selection:
                guard result.changed > 0 else { self.statusModel.message = "No matching blocks changed · \(result.protected) protected"; return }
                self.acceptTarget(result.value,target: target,label: label)
                self.statusModel.message = "\(label) · \(result.changed) blocks · \(result.protected) protected · Apply or Cancel"
            }
        }
    }
}
