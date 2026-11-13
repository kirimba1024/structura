import PixelUI
import SwiftUI

package struct RotationValuesPanel: View {
    package let axes: [Int]
    package let values: (Int) -> Binding<Double>
    package let detail: (Int) -> String
    package let reset: () -> Void
    package let finish: () -> Void

    package init(
        axes: [Int], values: @escaping (Int) -> Binding<Double>, detail: @escaping (Int) -> String, reset: @escaping () -> Void, finish: @escaping () -> Void
    ) {
        self.axes = axes
        self.values = values
        self.detail = detail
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
                            detail: detail(axis))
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
