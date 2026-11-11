import SwiftUI

package struct PixelIntegerField: View {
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
        TextField("", value: $value, formatter: formatter).modifier(PixelTextFieldAppearance())
            .accessibilityLabel(title).hoverHint(title + " · \(range.lowerBound)…\(range.upperBound)\n" + detail)
    }

    private var formatter: NumberFormatter {
        let value = NumberFormatter()
        value.numberStyle = .decimal
        value.usesGroupingSeparator = false
        value.allowsFloats = false
        value.minimum = NSNumber(value: range.lowerBound)
        value.maximum = NSNumber(value: range.upperBound)
        return value
    }
}
