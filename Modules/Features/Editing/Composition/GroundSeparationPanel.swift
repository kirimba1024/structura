import Editing
import DataUI
import PixelUI
import SwiftUI

struct GroundSeparationPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        DisclosureGroup("Terrain cleanup…") {
            VStack(alignment: .leading,spacing: 6) {
                Button("Remove ground") { editing.removeGround() }
                    .buttonStyle(PixelButtonStyle(expands: true))
                    .hoverHint("Remove ground\nCreate a virtual copy, keeping building materials, enclosed rooms and walls. Remove connected landscape at the edge. Always keep takes priority; blocks with data are protected. Stone buildings and open basements may need thicker walls or a tighter selection.")
                Stepper("Keep wall thickness: \(editing.groundModel.groundWallThickness)",value: $editing[dynamicMember: \.groundModel.groundWallThickness],in: 1...4)
                MaterialChoices(title: "Always keep",expression: $editing[dynamicMember: \.groundModel.groundKeep],materials: editing.exportMaterials)
                MaterialChoices(title: "Also remove",expression: $editing[dynamicMember: \.groundModel.groundRemove],materials: editing.exportMaterials)
                Button("Remove foliage") { editing.removeFoliage() }.buttonStyle(PixelButtonStyle(expands: true))
                    .hoverHint("Remove foliage\nRemove leaves, plants and vines inside the selection, keeping logs and blocks with data. Preview first; Undo restores the accepted change.")
                Toggle("Keep crops",isOn: $editing[dynamicMember: \.groundModel.keepCrops])
                GroundLayerPanel(editing: editing)
            }
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil || editing.selectedEntity != nil)
    }
}
