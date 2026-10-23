import SwiftUI

package struct IconActionButton: View {
    private let symbol: String
    private let title: String
    private let detail: String
    private let enabled: Bool
    private let selected: Bool
    private let disabledReason: String?
    private let action: () -> Void

    package init(_ symbol: String,title: String,detail: String,enabled: Bool = true,selected: Bool = false,disabledReason: String? = nil,action: @escaping () -> Void) {
        self.symbol = symbol; self.title = title; self.detail = detail; self.enabled = enabled; self.selected = selected; self.disabledReason = disabledReason; self.action = action
    }

    package init(_ symbol: String,hint: String,enabled: Bool = true,selected: Bool = false,disabledReason: String? = nil,action: @escaping () -> Void) {
        let parts = hint.split(separator: "\n",maxSplits: 1).map(String.init)
        self.init(symbol,title: parts.first ?? "",detail: parts.count > 1 ? parts[1] : "",enabled: enabled,selected: selected,disabledReason: disabledReason,action: action)
    }

    package var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16,weight: .medium)).symbolRenderingMode(.monochrome).frame(width: 20,height: 20).frame(maxWidth: .infinity)
        }
            .buttonStyle(PixelButtonStyle(expands: true,selected: selected,horizontalPadding: Appearance.grid)).frame(width: Appearance.controlHeight,height: Appearance.controlHeight)
            .disabled(!enabled || disabledReason != nil).hoverHint(title+"\n"+explanation).accessibilityLabel(title).accessibilityHint(explanation)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var explanation: String {
        detail+(disabledReason.map { "\nUnavailable: "+$0 } ?? "")
    }
}
