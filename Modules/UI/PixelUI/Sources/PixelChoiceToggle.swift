import SwiftUI

package struct PixelChoiceToggle<Value: Equatable>: View {
    @Binding private var selection: Value
    private let values: (Value, Value)
    private let symbol: (Value) -> String
    private let title: (Value) -> String
    private let detail: (Value) -> String

    package init(
        selection: Binding<Value>, values: (Value, Value), symbol: @escaping (Value) -> String,
        title: @escaping (Value) -> String, detail: @escaping (Value) -> String
    ) {
        _selection = selection
        self.values = values
        self.symbol = symbol
        self.title = title
        self.detail = detail
    }

    private var next: Value { selection == values.0 ? values.1 : values.0 }
    private var explanation: String { detail(selection) + "\nClick for " + title(next) + ". " + detail(next) }

    package var body: some View {
        IconActionButton(symbol(selection), title: title(selection), detail: explanation, selected: selection == values.0) {
            selection = next
        }
        .accessibilityValue(title(selection))
    }
}
