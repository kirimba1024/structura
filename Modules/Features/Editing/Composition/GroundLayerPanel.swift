import Editing
import DataUI
import PixelUI
import SwiftUI

struct GroundLayerPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        DisclosureGroup("Material layers…") {
            VStack(alignment: .leading,spacing: 6) {
                HStack {
                    Text("Y")
                    TextField("Minimum",value: $editing[dynamicMember: \.groundModel.layerMinimum],formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance())
                    Text("to")
                    TextField("Maximum",value: $editing[dynamicMember: \.groundModel.layerMaximum],formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance())
                }
                MaterialChoices(title: "Materials to change",expression: $editing[dynamicMember: \.groundModel.layerFilter],materials: editing.exportMaterials)
                HStack {
                    Text("Replace with")
                    ResourcePicker(identifier: $editing[dynamicMember: \.groundModel.layerReplacement],materials: editing.exportMaterials,kind: "block")
                }
                HStack {
                    Button("Replace layer") { editing.changeGroundLayer(erase: false) }
                    Button("Erase layer") { editing.changeGroundLayer(erase: true) }
                }.buttonStyle(PixelButtonStyle(expands: true))
                    .hoverHint("Material layers\nChange matching materials inside the selection and Y range, keeping blocks with data and entity positions. Use source coordinates; a virtual copy without an origin uses local Y.")
            }
        }
    }
}
