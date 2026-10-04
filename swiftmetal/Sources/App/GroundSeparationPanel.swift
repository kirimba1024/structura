import SwiftUI

struct GroundSeparationPanel: View {
    @ObservedObject var editing: EditingSession

    var body: some View {
        DisclosureGroup("Geometry…") {
            VStack(alignment: .leading,spacing: 6) {
                Button("Remove ground") { editing.removeGround() }
                    .buttonStyle(PixelButtonStyle(expands: true))
                Stepper("Keep wall thickness: \(editing.groundWallThickness)",value: $editing.groundWallThickness,in: 1...4)
                PanelNote("Creates a virtual copy. Keeps building materials, enclosed rooms and surrounding walls; removes connected landscape at the selection's edge. Stone buildings and open basements may need a thicker wall setting or a tighter selection.")
            }
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil || editing.selectedEntity != nil)
    }
}
