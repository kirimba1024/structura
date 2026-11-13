import DataUI
import Editing
import PixelUI
import SwiftUI
import WorldModel

struct GroundLayerPanel: View {
    @Bindable var editing: EditingSession
    var showsActions = true
    var replacing = true

    var body: some View {
        Section("Material layers") {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Appearance.grid) {
                    Text("Height").font(Appearance.note)
                    PixelIntegerField(
                        "Minimum height", value: $editing[dynamicMember: \.groundModel.layerMinimum],
                        range: CoordinateLimits.height.lowerBound...(CoordinateLimits.height.upperBound - 1), axis: 1,
                        detail: "Lower inclusive height in source blocks; a virtual copy without an origin uses local height.")
                    ActionIcon("arrow.right").accessibilityHidden(true)
                    PixelIntegerField(
                        "Maximum height", value: $editing[dynamicMember: \.groundModel.layerMaximum],
                        range: CoordinateLimits.height.lowerBound...(CoordinateLimits.height.upperBound - 1), axis: 1,
                        detail: "Upper inclusive height in source blocks; a virtual copy without an origin uses local height.")
                    Text("blocks").font(Appearance.note)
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
