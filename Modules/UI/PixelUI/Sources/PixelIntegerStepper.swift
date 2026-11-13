import SwiftUI

package struct PixelIntegerStepper: View {
    private let title: String
    @Binding private var value: Int
    private let range: ClosedRange<Int>
    private let detail: String
    private let step: Int
    private let axis: Int?

    package init(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int = 1, axis: Int? = nil, detail: String) {
        self.title = title
        _value = value
        self.range = range
        self.detail = detail
        self.step = step
        self.axis = axis
    }

    package var body: some View {
        let explanation = PixelIntegerField.explanation(range: range, detail: detail)
        let label = title + (axis.map { " · " + AxisPresentation.names[$0] } ?? "")
        HStack(spacing: Appearance.grid) {
            PixelIntegerField(title, value: $value, range: range, axis: axis, detail: detail).frame(minWidth: 40)
            Stepper(title, value: $value, in: range, step: step).labelsHidden().fixedSize()
                .modifier(WorkspaceToolControlFrame())
                .accessibilityLabel(label).accessibilityHint(explanation).hoverHint(label + "\n" + explanation)
        }.frame(height: Appearance.controlHeight)
    }
}
