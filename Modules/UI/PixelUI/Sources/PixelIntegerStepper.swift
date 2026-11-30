import SwiftUI

package struct PixelIntegerStepper: View {
    private let title: String
    @Binding private var value: Int
    private let range: ClosedRange<Int>
    private let detail: String
    private let axis: Int?

    package init(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, axis: Int? = nil, detail: String) {
        self.title = title
        _value = value
        self.range = range
        self.detail = detail
        self.axis = axis
    }

    package var body: some View {
        let explanation = PixelIntegerField.explanation(range: range, detail: detail)
        let label = title + (axis.map { " · " + AxisPresentation.names[$0] } ?? "")
        let inRange = range.contains(value)
        let increase: (() -> Void)? = inRange && value < range.upperBound ? { increment() } : nil
        let decrease: (() -> Void)? = inRange && value > range.lowerBound ? { decrement() } : nil
        HStack(spacing: Appearance.grid) {
            PixelIntegerField(title, value: $value, range: range, axis: axis, detail: detail).frame(minWidth: 40)
            Stepper(title, onIncrement: increase, onDecrement: decrease)
                .labelsHidden().fixedSize()
                .modifier(WorkspaceToolControlFrame())
                .accessibilityLabel(label).accessibilityValue(String(value)).accessibilityHint(explanation).hoverHint(label + "\n" + explanation)
        }.frame(height: Appearance.controlHeight)
    }

    private func increment() {
        if range.contains(value), value < range.upperBound { value += 1 }
    }

    private func decrement() {
        if range.contains(value), value > range.lowerBound { value -= 1 }
    }
}
