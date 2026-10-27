import Editing
import PixelUI
import Meshing
import WorldModel
import SwiftUI

struct BlockRotationPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                IconActionButton("arrow.counterclockwise",title: "Reset rotation",detail: "Return the selection to its starting rotation in this document. Undo restores its previous state; Save writes the document.") { editing.blockTransform.rotate(to: .identity,in: editing); editing.blockTransform.finish(in: editing) }
                PanelHelp("Rotation is relative to the selection, around world axes. Use the ±90° buttons in the scene, the controls below, or R / Shift-R around Y. An axis is unavailable when some selected blocks cannot turn around it.")
            }
            HStack(spacing: 4) {
                ForEach(BlockAxis.allCases,id: \.self) { axis in
                    VStack(spacing: 4) {
                        HStack(spacing: 2) {
                            TextField("",value: angle(axis),format: .number.precision(.fractionLength(0)))
                                .multilineTextAlignment(.trailing).onSubmit { editing.blockTransform.finish(in: editing) }
                            Text("°").foregroundStyle(Appearance.secondaryInk).accessibilityHidden(true)
                        }.modifier(PixelTextFieldAppearance(axis: axis.index,title: "Rotation",detail: "Turn the selection around this world axis in degrees, rounded to quarter turns. Press Return to finish one undoable rotation."))
                        HStack(spacing: Appearance.grid) {
                            IconActionButton("minus",title: "Rotate −90° around "+axis.rawValue,detail: "Turn the selection one quarter turn backwards around the world "+axis.rawValue+" axis. Undo restores its previous state.",borderColor: Appearance.axes[axis.index]) { turn(axis,-1) }
                            IconActionButton("plus",title: "Rotate +90° around "+axis.rawValue,detail: "Turn the selection one quarter turn forwards around the world "+axis.rawValue+" axis. Undo restores its previous state.",borderColor: Appearance.axes[axis.index]) { turn(axis,1) }
                        }.buttonStyle(PixelButtonStyle(expands: true))
                    }.disabled(!editing.rotationAxes.contains(axis))
                        .hoverHint(editing.rotationAxes.contains(axis) ? "Rotate around the world "+axis.rawValue+" axis" : "This selection cannot rotate around the world "+axis.rawValue+" axis")
                }
            }
        }.padding(8).disabled(editing.busy || editing.fileBusy || editing.isStamping || editing.virtualStructure != nil || editing.selectionCaptureUnavailable != nil || editing.preview != nil && editing.preview?.isPlacement != true)
    }

    private func turn(_ axis: BlockAxis,_ quarters: Int) {
        editing.blockTransform.rotate(around: axis,quarters: quarters,from: editing.blockTransform.rotation,in: editing)
        editing.blockTransform.finish(in: editing)
    }
    private func angle(_ axis: BlockAxis) -> Binding<Double> {
        Binding(get: { Double(editing.blockTransform.rotation.angles[axis.index]) },set: { degrees in
            guard degrees.isFinite,abs(degrees) < 1_000_000 else { return }
            var angles = editing.blockTransform.rotation.angles/90
            angles[axis.index] = Int((degrees/90).rounded())
            editing.blockTransform.rotate(to: .euler(angles),in: editing)
        })
    }
}
