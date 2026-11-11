import SwiftUI

package struct PixelIconToggle: View {
    private let symbol: String
    private let title: String
    private let detail: String
    @Binding private var isOn: Bool

    package init(_ symbol: String, title: String, detail: String, isOn: Binding<Bool>) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    package var body: some View {
        IconActionButton(symbol, title: title, detail: detail, selected: isOn) { isOn.toggle() }
            .accessibilityAddTraits(.isToggle).accessibilityValue(isOn ? "On" : "Off")
    }
}
