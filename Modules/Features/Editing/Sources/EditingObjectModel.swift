import Analysis
import PixelUI
import DataUI
import Diagnostics
import DataEditing
import Foundation
import Observation

@Observable @MainActor  package final class EditingObjectModel {
    package init() {}

    package let drafts = NBTDraftSession()
    package var objectNBT: String {
        get { drafts.blockText }
        set { drafts.blockText = newValue }
    }
    package var inspectedDataVersion = 0
    package var entitiesNBT: String {
        get { drafts.entityText }
        set { drafts.entityText = newValue }
    }
    package var nbtPath = "Items[0].Count"
    package var nbtValue = "64b"
    package var entitySummary = ""
    package var showsBlockInspector = false
    package var showsInventory = false
    package var showsCreatures = false
    package var inspectedState = ""
    package var inspectedObject = false
}
