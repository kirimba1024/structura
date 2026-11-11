import SwiftUI

package struct PixelIntegerStepper: View {
    private let title: String
    @Binding private var value: Int
    private let range: ClosedRange<Int>
    private let detail: String

    package init(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, detail: String) {
        self.title = title
        _value = value
        self.range = range
        self.detail = detail
    }

    package var body: some View {
        HStack(spacing: Appearance.grid) {
            PixelIntegerField(title, value: $value, range: range, detail: detail).frame(minWidth: 40)
            Stepper(title, value: $value, in: range).labelsHidden().fixedSize()
                .modifier(WorkspaceToolControlFrame())
                .accessibilityLabel(title).accessibilityHint(detail).hoverHint(title + "\n" + detail)
        }.frame(height: Appearance.controlHeight)
    }
}
