import Editing
import PixelUI
import Meshing
import WorldModel
import SwiftUI

struct BlockRotationPanel: View {
    @Bindable var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            Text("Rotation from selection · World axes · 90°").font(Appearance.note)
            HStack(spacing: 4) {
                ForEach(BlockAxis.allCases,id: \.self) { axis in
                    VStack(spacing: 4) {
                        Text(axis.rawValue).foregroundStyle(Appearance.axes[axis.index])
                        TextField(axis.rawValue,value: angle(axis),format: .number.precision(.fractionLength(0)))
                            .modifier(PixelTextFieldAppearance()).onSubmit { editing.blockTransform.finish(in: editing) }
                        HStack(spacing: 2) {
                            Button(axis.rawValue+"−") { turn(axis,-1) }.help("Rotate −90° around the world "+axis.rawValue+" axis")
                            Button(axis.rawValue+"+") { turn(axis,1) }.help("Rotate +90° around the world "+axis.rawValue+" axis")
                        }.buttonStyle(PixelButtonStyle(expands: true))
                    }.disabled(!editing.rotationAxes.contains(axis))
                        .help(editing.rotationAxes.contains(axis) ? "Rotate around the world "+axis.rawValue+" axis" : "This selection cannot rotate around the world "+axis.rawValue+" axis")
                }
            }
            Button("Reset rotation") {
                editing.blockTransform.rotate(to: .identity,in: editing); editing.blockTransform.finish(in: editing)
            }.buttonStyle(PixelButtonStyle(expands: true))
            PanelNote("Drag an available ring or its square handle. Axes require supported orientations for the entire selection.")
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
