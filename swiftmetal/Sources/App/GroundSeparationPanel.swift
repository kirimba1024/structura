import SwiftUI

struct GroundSeparationPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        DisclosureGroup("Geometry…") {
            VStack(alignment: .leading,spacing: 6) {
                Button("Remove ground") { editing.removeGround() }
                    .buttonStyle(PixelButtonStyle(expands: true))
                Stepper("Keep wall thickness: \(editing.groundModel.groundWallThickness)",value: $editing[dynamicMember: \.groundModel.groundWallThickness],in: 1...4)
                TextField("Keep: stone & y=-4..2",text: $editing[dynamicMember: \.groundModel.groundKeep]).modifier(PixelTextFieldAppearance())
                TextField("Remove: dirt | grass_block",text: $editing[dynamicMember: \.groundModel.groundRemove]).modifier(PixelTextFieldAppearance())
                PanelNote("Keep protects matching blocks and wins over Remove. Heights use world coordinates when the source has an origin, otherwise structure coordinates. Blocks with data stay protected.")
                PanelNote("Creates a virtual copy. Keeps building materials, enclosed rooms and surrounding walls; removes connected landscape at the selection's edge. Stone buildings and open basements may need a thicker wall setting or a tighter selection.")
                Button("Remove foliage") { editing.removeFoliage() }.buttonStyle(PixelButtonStyle(expands: true))
                Toggle("Keep crops",isOn: $editing[dynamicMember: \.groundModel.keepCrops])
                PanelNote("Leaves, plants and vines inside the selection. Keeps logs and blocks with data. Preview first; one Undo restores the accepted change.")
                GroundLayerPanel(editing: editing)
            }
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil || editing.selectedEntity != nil)
    }
}
