import DataUI
import Editing
import PixelUI
import SwiftUI
import WorldModel

struct GroundLayerPanel: View {
    @Bindable var editing: EditingSession
    var replacing = true

    var body: some View {
        let coordinates = heightCoordinates
        Section("Material layers") {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Appearance.grid) {
                    Text(coordinates.title).font(Appearance.note)
                    PixelIntegerField(
                        "Minimum height", value: $editing[dynamicMember: \.layerModel.minimum],
                        range: CoordinateLimits.height.lowerBound...(CoordinateLimits.height.upperBound - 1), axis: 1,
                        detail: "Inclusive lower limit. " + coordinates.detail)
                    ActionIcon("arrow.right").accessibilityHidden(true)
                    PixelIntegerField(
                        "Maximum height", value: $editing[dynamicMember: \.layerModel.maximum],
                        range: CoordinateLimits.height.lowerBound...(CoordinateLimits.height.upperBound - 1), axis: 1,
                        detail: "Inclusive upper limit. " + coordinates.detail)
                    Text("blocks").font(Appearance.note)
                }
                MaterialChoices(
                    title: "Materials to change", expression: $editing[dynamicMember: \.layerModel.filter], materials: editing.exportMaterials)
                if replacing {
                    HStack {
                        ActionIcon("arrow.right").frame(width: 28, height: 28).hoverHint(
                            "Replacement material\nUse this block for matching cells inside the height range.")
                        ResourcePicker(
                            identifier: $editing[dynamicMember: \.layerModel.replacement], materials: editing.exportMaterials, kind: "block",
                            blockMaterial: .block)
                    }
                }

            }
        }
    }

    private var heightCoordinates: (title: String, detail: String) {
        if let copy = editing.virtualStructure {
            if let origin = copy.origin {
                return ("Source Y", "Y at the copy's original position. The copy starts at Y=\(origin.y).")
            }
            return ("Copy Y", "Y in this copy, starting at Y=0.")
        }
        if editing.structure != nil {
            return ("Structure Y", "Y in this structure. A selection opened in Isolate starts at Y=0.")
        }
        return ("World Y", "Y in the current world.")
    }
}
