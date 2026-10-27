import Editing
import PixelUI
import Meshing
import WorldModel
import SwiftUI

struct BlockRotationPanel: View {
    @Bindable var editing: EditingSession
    var compact = false

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            if !compact { HStack(spacing: 4) {
                Spacer(minLength: 0)
                IconActionButton("arrow.counterclockwise",title: "Reset rotation",detail: "Return the selection to its starting rotation in this document. Undo restores its previous state; Save writes the document.") { editing.blockTransform.rotate(to: .identity,in: editing); editing.blockTransform.finish(in: editing) }
                PanelHelp("Rotation is relative to the selection, around world axes. Use the ±90° buttons in the scene, the controls below, or R / Shift-R around Y. An axis is unavailable when some selected blocks cannot turn around it.")
            } }
            HStack(spacing: 4) {
                ForEach(BlockAxis.allCases,id: \.self) { axis in
                    HStack(spacing: Appearance.grid) {
                        turnButton(axis,-1)
                        turnButton(axis,1)
                    }.frame(maxWidth: .infinity)
                    .disabled(!editing.rotationAxes.contains(axis))
                    .hoverHint(editing.rotationAxes.contains(axis) ? "Rotate around the world "+axis.rawValue+" axis" : "This selection cannot rotate around the world "+axis.rawValue+" axis")
                }
            }
        }.padding(compact ? 0 : 8).disabled(editing.busy || editing.fileBusy || editing.isStamping || editing.virtualStructure != nil || editing.selectionCaptureUnavailable != nil || editing.preview != nil && editing.preview?.isPlacement != true)
    }

    private func turnButton(_ axis: BlockAxis,_ quarters: Int) -> some View {
        let value = quarters < 0 ? "−90°" : "+90°",title = "Rotate "+value+" around "+axis.rawValue
        return Button { turn(axis,quarters) } label: { Text(value).font(Appearance.note).monospacedDigit() }
            .buttonStyle(PixelButtonStyle(expands: true,horizontalPadding: 2,borderColor: Appearance.axes[axis.index]))
            .hoverHint(title+"\nTurn the selection one quarter turn around world "+axis.rawValue+". Undo restores its previous state.",priority: 1)
            .accessibilityLabel(title)
    }

    private func turn(_ axis: BlockAxis,_ quarters: Int) {
        editing.blockTransform.rotate(around: axis,quarters: quarters,from: editing.blockTransform.rotation,in: editing)
        editing.blockTransform.finish(in: editing)
    }
}
