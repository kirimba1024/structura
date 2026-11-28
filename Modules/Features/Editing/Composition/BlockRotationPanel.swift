import Editing
import Meshing
import PixelUI
import SwiftUI
import WorldModel

struct BlockRotationPanel: View {
    @Bindable var editing: EditingSession
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !compact {
                PixelActionGroup {
                    IconActionButton(
                        "arrow.counterclockwise", title: "Reset rotation",
                        detail: "Return the selection to its starting rotation in this document. Undo restores its previous state; Save writes the document."
                    ) {
                        editing.blockTransform.rotate(to: .identity, in: editing)
                        editing.blockTransform.finish(in: editing)
                    }
                    PanelHelp(
                        "Rotation is relative to the selection, around world axes. Use the ±90° buttons in the scene, the controls below, or R / Shift-R around Y. Block orientations turn where Minecraft supports them; other blocks keep their original properties. Undo restores the selection."
                    )
                }
            }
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
            }
        }.padding(compact ? 0 : 8).disabled(reason: unavailable)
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
            detail: "Turn the selection one quarter turn around world " + axis.rawValue + ". Undo restores its previous state.",
            borderColor: Appearance.axes[axis.index]
        ) { turn(axis, quarters) }
    }

    private func turn(_ axis: BlockAxis, _ quarters: Int) {
        editing.blockTransform.rotate(around: axis, quarters: quarters, from: editing.blockTransform.rotation, in: editing)
        editing.blockTransform.finish(in: editing)
    }
}
