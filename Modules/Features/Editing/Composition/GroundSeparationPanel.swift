import DataUI
import Editing
import PixelUI
import SwiftUI

struct GroundSeparationPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        Section("Terrain cleanup") {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Appearance.grid) {
                    IconActionButton(
                        "mountain.2", title: "Remove ground",
                        detail:
                            "Create a virtual copy that keeps building materials, enclosed rooms and walls while removing connected landscape at the edge. Always keep takes priority; blocks with data are protected."
                    ) { editing.removeGround() }
                    IconActionButton(
                        "leaf", title: "Remove foliage",
                        detail:
                            "Preview removing leaves, plants and vines inside the selection. Logs and blocks with data stay unchanged. Undo restores the accepted change."
                    ) { editing.removeFoliage() }
                    IconActionButton("carrot", title: "Keep crops", detail: "Preserve crops when removing foliage.", selected: editing.groundModel.keepCrops) {
                        editing.groundModel.keepCrops.toggle()
                    }
                    PixelIntegerField(
                        "Wall thickness", value: $editing[dynamicMember: \.groundModel.groundWallThickness], range: 1...4,
                        detail: "Thickness in blocks to keep around enclosed rooms when removing ground."
                    ).frame(width: 56)
                }
                MaterialChoices(
                    title: "Always keep", symbol: "shield", expression: $editing[dynamicMember: \.groundModel.groundKeep], materials: editing.exportMaterials)
                MaterialChoices(
                    title: "Also remove", symbol: "eraser", expression: $editing[dynamicMember: \.groundModel.groundRemove], materials: editing.exportMaterials)
                GroundLayerPanel(editing: editing)
            }
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil || editing.selectedEntity != nil)
    }
}
