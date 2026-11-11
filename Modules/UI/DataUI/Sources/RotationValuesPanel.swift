import PixelUI
import SwiftUI

package struct RotationValuesPanel: View {
    package let axes: [Int]
    package let values: (Int) -> Binding<Double>
    package let reset: () -> Void
    package let finish: () -> Void

    package init(axes: [Int], values: @escaping (Int) -> Binding<Double>, reset: @escaping () -> Void, finish: @escaping () -> Void) {
        self.axes = axes
        self.values = values
        self.reset = reset
        self.finish = finish
    }

    package var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(axes, id: \.self) { axis in
                TextField("", value: values(axis), format: .number.precision(.fractionLength(0...2)))
                    .modifier(
                        PixelAngleFieldAppearance(
                            pitch: axis != 1, title: axis == 1 ? "Body facing · yaw" : "Head tilt · pitch",
                            detail: axis == 1
                                ? "Turn left or right around world Y. 0° faces south, 90° west, 180° north and −90° east. Press Return to finish the rotation."
                                : "Look up or down around the object's local X axis. 0° is level, −90° looks straight up and 90° straight down.")
                    )
                    .onSubmit(finish)
            }
            IconActionButton(
                "arrow.counterclockwise", title: axes == [1] ? "Reset body facing" : axes == [0] ? "Reset head tilt" : "Reset rotation",
                detail: "Set the displayed angles to 0°. The position stays unchanged. Undo restores the previous rotation.", action: reset
            ).frame(width: 28)
        }.font(Appearance.note).monospacedDigit()
    }
}
