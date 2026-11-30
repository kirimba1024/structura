import DataEditing
import Foundation
import Observation

@Observable @MainActor package final class EditingObjectModel {
    package init() {}

    package let dataInput = NBTEditInput()
    package var objectNBT: String {
        get { dataInput.blockText }
        set { dataInput.blockText = newValue }
    }
    package var inspectedDataVersion = 0
    package var entitiesNBT: String {
        get { dataInput.entityText }
        set { dataInput.entityText = newValue }
    }
    package var nbtPath = ""
    package var nbtValue = ""
    package var hasBatchNBTInput: Bool { !nbtPath.isEmpty || !nbtValue.isEmpty }

    @discardableResult package func clearBatchNBTInput() -> Bool {
        guard hasBatchNBTInput else { return false }
        nbtPath = ""
        nbtValue = ""
        return true
    }
    package var entitySummary = ""
    package var inspectedState = ""
    package var inspectedObject = false
}
