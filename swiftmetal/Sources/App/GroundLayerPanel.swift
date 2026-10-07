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
                TextField("Only: dirt | sand",text: $editing[dynamicMember: \.groundModel.layerFilter]).modifier(PixelTextFieldAppearance())
                TextField("Replace with: minecraft:stone",text: $editing[dynamicMember: \.groundModel.layerReplacement]).modifier(PixelTextFieldAppearance())
                HStack {
                    Button("Replace layer") { editing.changeGroundLayer(erase: false) }
                    Button("Erase layer") { editing.changeGroundLayer(erase: true) }
                }.buttonStyle(PixelButtonStyle(expands: true))
                PanelNote("Changes matching materials inside the selection and Y range. Keeps blocks with data and entity positions. Uses source coordinates; a virtual copy without an origin uses local Y.")
            }
        }
    }
}
