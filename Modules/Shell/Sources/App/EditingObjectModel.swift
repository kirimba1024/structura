import DataEditing
import Foundation
import Observation

@Observable @MainActor final class EditingObjectModel {
    let drafts = NBTDraftSession()
    var objectNBT: String {
        get { drafts.blockText }
        set { drafts.blockText = newValue }
    }
    var inspectedDataVersion = 0
    var entitiesNBT: String {
        get { drafts.entityText }
        set { drafts.entityText = newValue }
    }
    var nbtPath = "Items[0].Count"
    var nbtValue = "64b"
    var entitySummary = ""
    var showsBlockInspector = false
    var showsInventory = false
    var showsCreatures = false
    var inspectedState = ""
    var inspectedObject = false
}
