import PixelUI
import Meshing
import SwiftUI

package struct RotationValuesPanel: View {
    package let labels: [String]
    package let axes: [Int]
    package let relative: (Int) -> Binding<Double>
    package let absolute: (Int) -> Binding<Double>
    package let resetRelative: () -> Void
    package let resetAbsolute: () -> Void
    package let finish: () -> Void

    package var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Color.clear.frame(width: 58,height: 1)
                ForEach(axes, id: \.self) { axis in Text(labels[axis]).foregroundStyle(Appearance.axes[axis]).frame(maxWidth: .infinity) }
                Color.clear.frame(width: 20,height: 1)
            }
            row("Relative",values: relative,reset: resetRelative)
            row("Absolute",values: absolute,reset: resetAbsolute)
        }.font(Appearance.note).monospacedDigit()
    }

    private func row(_ label: String,values: @escaping (Int) -> Binding<Double>,reset: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(label).frame(width: 58,alignment: .leading)
            ForEach(axes,id: \.self) { axis in
                TextField(label+" "+labels[axis],value: values(axis),format: .number.precision(.fractionLength(0...2)))
                    .modifier(PixelTextFieldAppearance()).onSubmit(finish)
                    .help(label+" "+labels[axis]+" rotation in degrees")
            }
            Button(action: reset) { Image(systemName: "arrow.counterclockwise").frame(width: 16,height: 16) }
                .buttonStyle(.plain).help("Reset "+label.lowercased()+" rotation").accessibilityLabel("Reset "+label.lowercased()+" rotation")
        }
    }
    package init(labels: [String], axes: [Int], relative: @escaping (Int) -> Binding<Double>, absolute: @escaping (Int) -> Binding<Double>, resetRelative: @escaping () -> Void, resetAbsolute: @escaping () -> Void, finish: @escaping () -> Void) {
        self.labels = labels
        self.axes = axes
        self.relative = relative
        self.absolute = absolute
        self.resetRelative = resetRelative
        self.resetAbsolute = resetAbsolute
        self.finish = finish
    }
}
