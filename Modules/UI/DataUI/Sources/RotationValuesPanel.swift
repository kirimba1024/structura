import PixelUI
import SwiftUI

package struct RotationValuesPanel: View {
    package let axes: [Int]
    package let values: (Int) -> Binding<Double>
    package let reset: () -> Void
    package let finish: () -> Void

    package init(axes: [Int],values: @escaping (Int) -> Binding<Double>,reset: @escaping () -> Void,finish: @escaping () -> Void) {
        self.axes = axes; self.values = values; self.reset = reset; self.finish = finish
    }

    package var body: some View {
        HStack(alignment: .bottom,spacing: 4) {
            ForEach(axes,id: \.self) { axis in
                VStack(alignment: .leading,spacing: 4) {
                    Text(axis == 1 ? "Facing · °" : "Tilt · °").foregroundStyle(Appearance.axes[axis])
                    TextField(axis == 1 ? "Facing in degrees" : "Tilt in degrees",value: values(axis),format: .number.precision(.fractionLength(0...2)))
                        .modifier(PixelTextFieldAppearance()).onSubmit(finish)
                }.hoverHint(axis == 1 ? "Facing · Yaw\nTurn left or right around world Y. 0° faces south, 90° west, 180° north and −90° east. Press Return to finish the rotation." : "Tilt · Pitch\nLook up or down around the object's local X axis. 0° is level, −90° looks straight up and 90° straight down.")
            }
            IconActionButton("arrow.counterclockwise",title: "Reset rotation",detail: "Set facing and tilt to 0°. The object faces south and stays at its current position. Undo restores the previous rotation.",action: reset).frame(width: 28)
        }.font(Appearance.note).monospacedDigit()
    }
}
