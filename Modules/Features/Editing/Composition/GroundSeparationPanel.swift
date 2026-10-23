import Editing
import DataUI
import PixelUI
import SwiftUI

struct GroundSeparationPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        DisclosureGroup("Terrain cleanup…") {
            VStack(alignment: .leading,spacing: 6) {
                IconActionButton("mountain.2",title:"Remove ground",detail:"Create a virtual copy that keeps building materials, enclosed rooms and walls while removing connected landscape at the edge. Always keep takes priority; blocks with data are protected.") { editing.removeGround() }
                Stepper("Keep wall thickness: \(editing.groundModel.groundWallThickness)",value: $editing[dynamicMember: \.groundModel.groundWallThickness],in: 1...4)
                MaterialChoices(title: "Always keep",expression: $editing[dynamicMember: \.groundModel.groundKeep],materials: editing.exportMaterials)
                MaterialChoices(title: "Also remove",expression: $editing[dynamicMember: \.groundModel.groundRemove],materials: editing.exportMaterials)
                IconActionButton("leaf",title:"Remove foliage",detail:"Preview removing leaves, plants and vines inside the selection. Logs and blocks with data stay unchanged. Undo restores the accepted change.") { editing.removeFoliage() }
                Toggle("Keep crops",isOn: $editing[dynamicMember: \.groundModel.keepCrops])
                GroundLayerPanel(editing: editing)
            }
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil || editing.selectedEntity != nil)
    }
}
