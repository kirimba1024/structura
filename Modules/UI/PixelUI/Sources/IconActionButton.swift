import SwiftUI

package struct IconActionButton: View {
    private let symbol: String
    private let title: String
    private let detail: String
    private let enabled: Bool
    private let selected: Bool
    private let action: () -> Void

    package init(_ symbol: String,title: String,detail: String,enabled: Bool = true,selected: Bool = false,action: @escaping () -> Void) {
        self.symbol = symbol; self.title = title; self.detail = detail; self.enabled = enabled; self.selected = selected; self.action = action
    }

    package var body: some View {
        Button(action: action) { Image(systemName: symbol).frame(maxWidth: .infinity) }
            .buttonStyle(PixelButtonStyle(expands: true,selected: selected)).frame(height: Appearance.controlHeight)
            .disabled(!enabled).help(title+"\n"+detail).accessibilityLabel(title).accessibilityHint(detail)
    }
}
