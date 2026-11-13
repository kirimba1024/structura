import SwiftUI

package struct PixelDecimalField: View {
    private let title: String
    @Binding private var value: Double
    private let lower: Double
    private let upper: Double
    private let includesUpper: Bool
    private let axis: Int?
    private let detail: String

    package init(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, axis: Int? = nil, detail: String) {
        self.init(title, value: value, lower: range.lowerBound, upper: range.upperBound, includesUpper: true, axis: axis, detail: detail)
    }

    package init(_ title: String, value: Binding<Double>, range: Range<Double>, axis: Int? = nil, detail: String) {
        self.init(title, value: value, lower: range.lowerBound, upper: range.upperBound, includesUpper: false, axis: axis, detail: detail)
    }

    private init(_ title: String, value: Binding<Double>, lower: Double, upper: Double, includesUpper: Bool, axis: Int?, detail: String) {
        self.title = title
        _value = value
        self.lower = lower
        self.upper = upper
        self.includesUpper = includesUpper
        self.axis = axis
        self.detail = detail
    }

    package var body: some View {
        TextField(
            "",
            value: Binding(
                get: { value },
                set: { next in
                    if next.isFinite, next >= lower, includesUpper ? next <= upper : next < upper { value = next }
                }), formatter: formatter
        ).modifier(PixelTextFieldAppearance(axis: axis, title: title, detail: explanation))
    }

    private var explanation: String {
        let style = FloatingPointFormatStyle<Double>.number.grouping(.never)
        let bounds = includesUpper ? lower.formatted(style) + "…" + upper.formatted(style) : lower.formatted(style) + " ≤ value < " + upper.formatted(style)
        return "Range: " + bounds + ".\n" + detail
    }

    private var formatter: NumberFormatter {
        let result = NumberFormatter()
        result.numberStyle = .decimal
        result.usesGroupingSeparator = false
        result.usesSignificantDigits = true
        result.minimumSignificantDigits = 1
        result.maximumSignificantDigits = 17
        result.minimum = NSNumber(value: lower)
        result.maximum = NSNumber(value: includesUpper ? upper : upper.nextDown)
        return result
    }
}
