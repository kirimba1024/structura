import Editing
import PixelUI
import SwiftUI
import WorldModel

struct BlockRotationPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        PixelActionGroup(columns: 3) {
            ForEach(BlockAxis.allCases, id: \.self) { axis in
                HStack(spacing: Appearance.grid) {
                    Text(axis.rawValue).font(Appearance.note).foregroundStyle(Appearance.axes[axis.index])
                    turnButton(axis, -1)
                    turnButton(axis, 1)
                }.fixedSize()
                    .disabled(
                        reason: editing.rotationAxes.contains(axis) ? nil : "This selection cannot rotate around the world " + axis.rawValue + " axis")
            }
        }.disabled(reason: unavailable)
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if editing.isStamping { return "Select placed contents before rotating them" }
        if editing.virtualStructure != nil { return "Place this virtual structure before rotating its contents" }
        if let reason = editing.selectionCaptureUnavailable { return reason }
        return editing.preview != nil && editing.preview?.isPlacement != true ? "Apply or cancel the current preview first" : nil
    }

    private func turnButton(_ axis: BlockAxis, _ quarters: Int) -> some View {
        let value = quarters < 0 ? "−90°" : "+90°"
        let title = "Rotate " + value + " around " + axis.rawValue
        return IconActionButton(
            quarters < 0 ? CommandIcon.rotateLeft.symbol : CommandIcon.rotate.symbol, title: title,
            detail: "Turn the selection one quarter turn around world " + axis.rawValue + ". In Preview, choose Apply or Cancel.",
            borderColor: Appearance.axes[axis.index]
        ) { turn(axis, quarters) }
    }

    private func turn(_ axis: BlockAxis, _ quarters: Int) {
        editing.blockTransform.rotate(around: axis, quarters: quarters, from: editing.blockTransform.rotation, in: editing)
        editing.blockTransform.finish(in: editing)
    }
}
