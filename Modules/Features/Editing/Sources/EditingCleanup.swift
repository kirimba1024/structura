import DataEditing
import Formats
import Foundation
import Meshing
import Voxel
import WorldModel

extension EditingSession {
    package func removeFoliage() {
        guard !busy, preview == nil, selectedEntity == nil else { return }
        let guide = exportMaterials?.guide
        let keepCrops = groundModel.keepCrops
        prepareTarget("Removing foliage") { source, _, check in
            try FoliageCleanup.build(source, guide: guide, keepCrops: keepCrops, check: check)
        } receive: { result, target in
            switch target {
            case .virtual:
                self.acceptTarget(result.value, target: target, label: "Remove foliage")
                self.statusModel.message = "Virtual copy · \(result.removed) foliage blocks removed · \(result.protected) protected"
            case .selection:
                guard result.removed > 0 else {
                    self.statusModel.message = "No foliage removed · \(result.protected) protected"
                    return
                }
                self.acceptTarget(result.value, target: target, label: "Remove foliage")
                self.statusModel.message = "Remove foliage · \(result.removed) blocks · \(result.protected) protected"
            }
        }
    }

    package var layerHeightProblem: String? {
        do {
            _ = try GroundLayer.heightRange(minimum: layerModel.minimum, maximum: layerModel.maximum)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    package func changeGroundLayer(erase: Bool) {
        guard !busy, preview == nil, selectedEntity == nil else { return }
        let minimum = layerModel.minimum
        let maximum = layerModel.maximum
        let filter = layerModel.filter
        let replacement = layerModel.replacement
        let label = erase ? "Erase material layer" : "Replace material layer"
        let files = files
        prepareTarget(
            label,
            preflight: { () async throws -> BlockState? in
                _ = try GroundLayer.heightRange(minimum: minimum, maximum: maximum)
                guard !erase else { return nil }
                return try await files.run { try BlockMaterialRequirement.block.resolve(replacement) }
            }
        ) { source, origin, state, _, check in
            try GroundLayer.build(
                source, origin: origin, minimum: minimum, maximum: maximum, filter: filter, replacement: state, check: check)
        } receive: { result, target in
            switch target {
            case .virtual:
                self.acceptTarget(result.value, target: target, label: label)
                self.statusModel.message = "Virtual copy · \(result.changed) blocks changed · \(result.protected) protected"
            case .selection:
                guard result.changed > 0 else {
                    self.statusModel.message = "No matching blocks changed · \(result.protected) protected"
                    return
                }
                self.acceptTarget(result.value, target: target, label: label)
                self.statusModel.message = "\(label) · \(result.changed) blocks · \(result.protected) protected"
            }
        }
    }
}
