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
        TextField("", value: $value, formatter: IntegerFieldFormatter(range: range)).modifier(
            PixelTextFieldAppearance(axis: axis, title: title, detail: Self.explanation(range: range, detail: detail)))
    }

    package static func explanation(range: ClosedRange<Int>, detail: String) -> String {
        "Range: \(range.lowerBound)…\(range.upperBound).\n" + detail
    }

}

private final class IntegerFieldFormatter: Formatter, @unchecked Sendable {
    private let range: ClosedRange<Int>

    init(range: ClosedRange<Int>) {
        self.range = range
        super.init()
    }

    required init?(coder: NSCoder) { return nil }

    override func copy(with zone: NSZone? = nil) -> Any { IntegerFieldFormatter(range: range) }

    override func string(for object: Any?) -> String? {
        guard let value = object as? Int else { return nil }
        return String(value)
    }

    override func getObjectValue(
        _ object: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String,
        errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) -> Bool {
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−", with: "-")
        guard let value = Int(text), range.contains(value) else {
            object?.pointee = nil
            error?.pointee = "Enter a whole number from \(range.lowerBound) to \(range.upperBound)." as NSString
            return false
        }
        object?.pointee = NSNumber(value: value)
        return true
    }
}
