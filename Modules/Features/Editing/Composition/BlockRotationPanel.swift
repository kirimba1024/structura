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
                Button { editing.blockTransform.rotate(to: .identity,in: editing); editing.blockTransform.finish(in: editing) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).frame(width: 24,height: 28).hoverHint("Reset rotation").accessibilityLabel("Reset rotation")
                PanelHelp("Rotation is relative to the selection, around world axes. Use the curved ±90° buttons in the scene, the controls below, or R / Shift-R around Y. An axis is unavailable when some selected blocks cannot turn around it.")
            }
            HStack(spacing: 4) {
                ForEach(BlockAxis.allCases,id: \.self) { axis in
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            Text(axis.rawValue).foregroundStyle(Appearance.axes[axis.index])
                            TextField(axis.rawValue,value: angle(axis),format: .number.precision(.fractionLength(0)))
                                .modifier(PixelTextFieldAppearance()).onSubmit { editing.blockTransform.finish(in: editing) }
                        }
                        HStack(spacing: 2) {
                            Button(axis.rawValue+"−") { turn(axis,-1) }.hoverHint("Rotate −90° around the world "+axis.rawValue+" axis")
                            Button(axis.rawValue+"+") { turn(axis,1) }.hoverHint("Rotate +90° around the world "+axis.rawValue+" axis")
                        }.buttonStyle(PixelButtonStyle(expands: true))
                    }.disabled(!editing.rotationAxes.contains(axis))
                        .hoverHint(editing.rotationAxes.contains(axis) ? "Rotate around the world "+axis.rawValue+" axis" : "This selection cannot rotate around the world "+axis.rawValue+" axis")
                }
            }
        }.padding(8).disabled(editing.busy || editing.fileBusy || editing.isStamping || editing.virtualStructure != nil || editing.preview != nil && editing.preview?.isPlacement != true)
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
