import SwiftUI

package struct PixelChoiceToggle<Value: Equatable>: View {
    @Binding private var selection: Value
    private let values: (Value, Value)
    private let symbol: (Value) -> String
    private let title: (Value) -> String
    private let detail: (Value) -> String
    @Environment(\.isEnabled) private var enabled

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
        Button {
            guard enabled else { return }
            selection = next
        } label: {
            ZStack(alignment: .leading) {
                label(values.0).hidden().accessibilityHidden(true)
                label(values.1).hidden().accessibilityHidden(true)
                label(selection)
            }.fixedSize()
        }
        .buttonStyle(PixelButtonStyle(selected: true, horizontalPadding: Appearance.grid))
        .hoverHint(title(selection) + "\n" + explanation)
        .accessibilityLabel(title(selection)).accessibilityValue(title(selection)).accessibilityHint(explanation)
        .accessibilityAddTraits(.isSelected)
    }

    private func label(_ value: Value) -> some View {
        HStack(spacing: Appearance.grid) {
            ActionIcon(symbol(value)).font(.system(size: Appearance.inlineIconSize, weight: .medium))
                .frame(width: Appearance.inlineIconSize, height: Appearance.inlineIconSize)
            Text(title(value)).lineLimit(1)
        }
    }
}
