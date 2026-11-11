import Foundation
import Meshing
import Minecraft
import Voxel
import WorldModel

extension EditingSession {
    package var canSaveToSource: Bool { worldDataVersion.map { JavaWriteSupport.worldVersions.contains($0) } ?? true }
    package var canChangeApplyMode: Bool {
        !retired && !busy && !fileBusy && !preparingGroupMove && !brushModel.strokeActive && !placement.reading && !placement.confirming
            && !blockTransform.isRunning && !gestureQueue.pending
    }
    package var saveRestriction: String? {
        guard !canSaveToSource, let worldDataVersion else { return nil }
        return
            "World Save unavailable · Saving supports Java 1.18–\(MinecraftTarget.name). This world uses DataVersion \(worldDataVersion). Export a selection as a structure to edit it separately."
    }
    package var saveNotice: String? { saveRestriction ?? statusModel.saveNotice }
    package func setApplyImmediately(_ value: Bool) {
        guard canChangeApplyMode, preview == nil else { return }
        brushModel.applyImmediately = value
    }
}
