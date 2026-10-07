import Foundation
import Observation

@Observable @MainActor final class EditingObjectModel {
    var objectNBT = ""
    var inspectedDataVersion = 0
    var entitiesNBT = ""
    var nbtPath = "Items[0].Count"
    var nbtValue = "64b"
    var entitySummary = ""
    var showsBlockInspector = false
    var showsInventory = false
    var showsCreatures = false
    var inspectedState = ""
    var inspectedObject = false
}
