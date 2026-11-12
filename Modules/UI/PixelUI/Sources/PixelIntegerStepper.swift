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
        HStack(spacing: Appearance.grid) {
            PixelIntegerField(title, value: $value, range: range, axis: axis, detail: detail).frame(minWidth: 40)
            Stepper(title, value: $value, in: range, step: step).labelsHidden().fixedSize()
                .modifier(WorkspaceToolControlFrame())
                .accessibilityLabel(title).accessibilityHint(detail).hoverHint(title + "\n" + detail)
        }.frame(height: Appearance.controlHeight)
    }
}
