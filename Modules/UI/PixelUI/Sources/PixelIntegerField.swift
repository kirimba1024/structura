import SwiftUI

package struct PixelIntegerField: View {
    private let title: String
    @Binding private var value: Int
    private let range: ClosedRange<Int>
    private let axis: Int?
    private let detail: String

    package init(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, axis: Int? = nil, detail: String) {
        self.title = title
        _value = value
        self.range = range
        self.axis = axis
        self.detail = detail
    }

    package var body: some View {
        TextField("", value: $value, formatter: formatter).modifier(
            PixelTextFieldAppearance(axis: axis, title: title, detail: Self.explanation(range: range, detail: detail)))
    }

    static func explanation(range: ClosedRange<Int>, detail: String) -> String {
        "Range: \(range.lowerBound)…\(range.upperBound).\n" + detail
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
