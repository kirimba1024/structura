import AppKit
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
            ActionIcon(symbol,size: 24).frame(width: 24,height: 24).frame(maxWidth: .infinity)
        }
            .buttonStyle(PixelButtonStyle(expands: true,selected: selected,horizontalPadding: 2,borderColor: borderColor)).frame(width: Appearance.controlHeight,height: Appearance.controlHeight)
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
    private let size: CGFloat
    @Environment(\.actionIconImages) private var images
    @Environment(\.isEnabled) private var enabled
    package init(_ symbol: String,size: CGFloat = 16) { self.symbol = symbol;self.size = size }
    package var body: some View {
        if !symbol.isEmpty {
            Group {
                if let image = images.image(symbol,size: size) {
                    Image(decorative: image,scale: 1).renderingMode(.original).resizable().interpolation(.none)
                } else {
                    let name = PixelActionSymbols.systemSymbol(symbol)
                    Image(systemName: NSImage(systemSymbolName: name,accessibilityDescription: nil) == nil ? "square.dashed" : name)
                        .resizable().scaledToFit().symbolRenderingMode(.monochrome)
                }
            }.frame(width: size,height: size).opacity(enabled ? 1 : 0.4).contentShape(Rectangle())
        }
    }
}

package struct ActionIconImages: Sendable {
    package var compact: [String:CGImage] = [:]
    package var regular: [String:CGImage] = [:]
    package var large: [String:CGImage] = [:]
    package init() {}
    package func image(_ name: String,size: CGFloat) -> CGImage? {
        let values = size <= 16 ? compact : size >= 32 ? large : regular
        return values[name]
    }
}

private struct ActionIconImagesKey: EnvironmentKey {
    static let defaultValue = ActionIconImages()
}

extension EnvironmentValues {
    package var actionIconImages: ActionIconImages {
        get { self[ActionIconImagesKey.self] }
        set { self[ActionIconImagesKey.self] = newValue }
    }
}

package struct ActionLabel: View {
    private let title: String
    private let symbol: String
    package init(_ title: String,symbol: String) { self.title = title;self.symbol = symbol }
    package var body: some View {
        HStack(spacing: 4) { ActionIcon(symbol,size: 24);Text(title) }.accessibilityElement(children: .combine)
    }
}
