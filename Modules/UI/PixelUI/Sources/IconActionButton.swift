import SwiftUI

package struct IconActionButton: View {
    private let symbol: String
    private let title: String
    private let label: String?
    private let detail: String
    private let enabled: Bool
    private let selected: Bool
    private let disabledReason: String?
    private let action: () -> Void

    package init(_ symbol: String,label: String? = nil,title: String,detail: String,enabled: Bool = true,selected: Bool = false,disabledReason: String? = nil,action: @escaping () -> Void) {
        self.symbol = symbol; self.label = label; self.title = title; self.detail = detail; self.enabled = enabled; self.selected = selected; self.disabledReason = disabledReason; self.action = action
    }

    package var body: some View {
        Button(action: action) {
            if let label {
                HStack(spacing: 4) {
                    Image(systemName: symbol).frame(width: 16)
                    Text(label).lineLimit(1)
                }.frame(maxWidth: .infinity,alignment: .leading)
            } else { Image(systemName: symbol).frame(maxWidth: .infinity) }
        }
            .buttonStyle(PixelButtonStyle(expands: true,selected: selected)).frame(height: Appearance.controlHeight)
            .disabled(!enabled || disabledReason != nil).hoverHint(title+"\n"+explanation).accessibilityLabel(title).accessibilityHint(explanation)
    }

    private var explanation: String {
        detail+(disabledReason.map { "\nUnavailable: "+$0 } ?? "")
    }
}
