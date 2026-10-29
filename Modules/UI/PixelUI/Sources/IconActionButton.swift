import SwiftUI

package struct IconActionButton: View {
    private let symbol: String
    private let title: String
    private let detail: String
    private let enabled: Bool
    private let selected: Bool
    private let borderColor: Color?
    private let disabledReason: String?
    private let action: () -> Void
    @Environment(\.controlDisabledReason) private var inheritedReason

    package init(_ symbol: String,title: String,detail: String,enabled: Bool = true,selected: Bool = false,borderColor: Color? = nil,disabledReason: String? = nil,action: @escaping () -> Void) {
        self.symbol = symbol; self.title = title; self.detail = detail; self.enabled = enabled; self.selected = selected; self.borderColor = borderColor; self.disabledReason = disabledReason; self.action = action
    }

    package init(_ symbol: String,hint: String,enabled: Bool = true,selected: Bool = false,borderColor: Color? = nil,disabledReason: String? = nil,action: @escaping () -> Void) {
        let parts = hint.split(separator: "\n",maxSplits: 1).map(String.init)
        self.init(symbol,title: parts.first ?? "",detail: parts.count > 1 ? parts[1] : "",enabled: enabled,selected: selected,borderColor: borderColor,disabledReason: disabledReason,action: action)
    }

    package var body: some View {
        Button(action: action) {
            ActionIcon(symbol).font(.system(size: 16,weight: .medium)).symbolRenderingMode(.monochrome).frame(width: 20,height: 20).frame(maxWidth: .infinity)
        }
            .buttonStyle(PixelButtonStyle(expands: true,selected: selected,horizontalPadding: Appearance.grid,borderColor: borderColor)).frame(width: Appearance.controlHeight,height: Appearance.controlHeight)
            .hoverHint(title+"\n"+detail,priority: 1).accessibilityLabel(title).accessibilityHint(explanation)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .disabled(!enabled).disabled(reason: disabledReason)
    }

    private var explanation: String {
        detail+((inheritedReason ?? disabledReason).map { "\nUnavailable: "+$0 } ?? "")
    }
}

package struct ActionIcon: View {
    private let symbol: String
    package init(_ symbol: String) { self.symbol = symbol }
    package var body: some View {
        if !symbol.isEmpty {
            PixelActionGlyph(PixelActionSymbols.rows(symbol) == nil ? "questionmark.square.dashed" : symbol)
                .fill(style: FillStyle(antialiased: false)).frame(width: 16,height: 16)
                .contentShape(Rectangle())
        }
    }
}

package struct ActionLabel: View {
    private let title: String
    private let symbol: String
    package init(_ title: String,symbol: String) { self.title = title;self.symbol = symbol }
    package var body: some View {
        HStack(spacing: 4) { ActionIcon(symbol);Text(title) }.accessibilityElement(children: .combine)
    }
}
