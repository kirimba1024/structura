import DataUI
import Editing
import PixelUI
import SwiftUI

struct GroundLayerPanel: View {
    @Bindable var editing: EditingSession
    var showsActions = true
    var replacing = true

    var body: some View {
        Section("Material layers") {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    TextField("", value: $editing[dynamicMember: \.groundModel.layerMinimum], formatter: Formatter.blockCoordinate).modifier(
                        PixelTextFieldAppearance(
                            axis: 1, title: "Minimum height",
                            detail: "Lower end of the material layer in source coordinates; a virtual copy without an origin uses local height."))
                    ActionIcon("arrow.right").accessibilityHidden(true)
                    TextField("", value: $editing[dynamicMember: \.groundModel.layerMaximum], formatter: Formatter.blockCoordinate).modifier(
                        PixelTextFieldAppearance(
                            axis: 1, title: "Maximum height",
                            detail: "Upper end of the material layer in source coordinates; a virtual copy without an origin uses local height."))
                }
                MaterialChoices(
                    title: "Materials to change", expression: $editing[dynamicMember: \.groundModel.layerFilter], materials: editing.exportMaterials)
                if replacing {
                    HStack {
                        ActionIcon("arrow.right").frame(width: 28, height: 28).hoverHint(
                            "Replacement material\nUse this block for matching cells inside the height range.")
                        ResourcePicker(identifier: $editing[dynamicMember: \.groundModel.layerReplacement], materials: editing.exportMaterials, kind: "block")
                    }
                }
                if showsActions {
                    PixelActionGroup {
                        IconActionButton(
                            "paintbrush.pointed", title: "Replace layer",
                            detail:
                                "Replace matching materials inside the selection and height range. Blocks with data and entity positions stay unchanged; Apply accepts the preview."
                        ) { editing.changeGroundLayer(erase: false) }
                        IconActionButton(
                            "eraser", title: "Erase layer",
                            detail:
                                "Erase matching materials inside the selection and height range. Blocks with data and entity positions stay unchanged; Apply accepts the preview."
                        ) { editing.changeGroundLayer(erase: true) }
                    }.buttonStyle(PixelButtonStyle(expands: true))
                        .hoverHint(
                            "Material layers\nChange matching materials inside the selection and Y range, keeping blocks with data and entity positions. Use source coordinates; a virtual copy without an origin uses local Y."
                        )
                }
            }
        }
    }
}
