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

    package init(
        _ symbol: String, title: String, detail: String, enabled: Bool = true, selected: Bool = false, borderColor: Color? = nil, disabledReason: String? = nil,
        action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.enabled = enabled
        self.selected = selected
        self.borderColor = borderColor
        self.disabledReason = disabledReason
        self.action = action
    }

    package init(
        _ symbol: String, hint: String, enabled: Bool = true, selected: Bool = false, borderColor: Color? = nil, disabledReason: String? = nil,
        action: @escaping () -> Void
    ) {
        let parts = hint.split(separator: "\n", maxSplits: 1).map(String.init)
        self.init(
            symbol, title: parts.first ?? "", detail: parts.count > 1 ? parts[1] : "", enabled: enabled, selected: selected, borderColor: borderColor,
            disabledReason: disabledReason, action: action)
    }

    package var body: some View {
        Button(action: action) {
            ActionIcon(symbol, size: Appearance.iconSize)
        }
        .buttonStyle(
            PixelButtonStyle(expands: true, selected: selected, horizontalPadding: 0, borderColor: borderColor, bordered: false)
        ).frame(
            width: Appearance.controlHeight, height: Appearance.controlHeight
        )
        .hoverHint(title + "\n" + detail).accessibilityLabel(title).accessibilityHint(explanation)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(!enabled).disabled(reason: disabledReason)
    }

    private var explanation: String {
        detail + ((inheritedReason ?? disabledReason).map { "\nUnavailable: " + $0 } ?? "")
    }
}

package struct TextActionButton: View {
    private let title: String
    private let symbol: String?
    private let detail: String
    private let disabledReason: String?
    private let prominent: Bool
    private let expands: Bool
    private let hint: String?
    private let action: () -> Void
    @Environment(\.controlDisabledReason) private var inheritedReason

    package init(
        _ title: String, symbol: String? = nil, detail: String, disabledReason: String? = nil, prominent: Bool = false, expands: Bool = false,
        hint: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.detail = detail
        self.disabledReason = disabledReason
        self.prominent = prominent
        self.expands = expands
        self.hint = hint
        self.action = action
    }

    package var body: some View {
        Button(action: action) {
            if let symbol { ActionLabel(title, symbol: symbol) } else { Text(title) }
        }.buttonStyle(PixelButtonStyle(expands: expands, prominent: prominent))
            .hoverHint(hint ?? title + "\n" + detail).accessibilityLabel(title)
            .accessibilityHint(detail + ((inheritedReason ?? disabledReason).map { "\nUnavailable: " + $0 } ?? ""))
            .disabled(reason: disabledReason)
    }
}

package struct ActionIcon: View {
    private let symbol: String
    private let size: CGFloat?
    private let gameArtwork: Bool
    @Environment(\.actionIconImages) private var images
    @Environment(\.isEnabled) private var enabled
    package init(_ symbol: String, size: CGFloat? = nil, gameArtwork: Bool = false) {
        self.symbol = symbol
        self.size = size
        self.gameArtwork = gameArtwork
    }
    package var body: some View {
        if !symbol.isEmpty {
            Group {
                let imageSize = size ?? Appearance.inlineIconSize
                if gameArtwork, let image = images.image(symbol, size: imageSize) {
                    Image(decorative: image, scale: 1).renderingMode(.original).resizable().interpolation(.none)
                        .frame(width: imageSize, height: imageSize)
                } else if !gameArtwork, let image = CommandIcon(symbol: symbol)?.template {
                    Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
                        .frame(width: imageSize, height: imageSize)
                } else if let size {
                    let image = systemImage
                    ViewThatFits {
                        image.fixedSize()
                        image.resizable().scaledToFit()
                    }.font(.system(size: min(size, Appearance.commandSymbolSize), weight: .medium))
                        .frame(width: size, height: size)
                } else {
                    systemImage
                }
            }.symbolRenderingMode(.monochrome).opacity(enabled ? 1 : 0.4).contentShape(Rectangle())
        }
    }

    private var systemImage: Image {
        let name = PixelActionSymbols.systemSymbol(symbol)
        return Image(systemName: NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil ? "square.dashed" : name)
    }
}

package struct ActionIconImages: Sendable {
    package var compact: [String: CGImage] = [:]
    package var regular: [String: CGImage] = [:]
    package var large: [String: CGImage] = [:]
    package init() {}
    package func image(_ name: String, size: CGFloat) -> CGImage? {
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
    package init(_ title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }
    package var body: some View {
        HStack(spacing: 4) {
            ActionIcon(symbol).font(.system(size: Appearance.inlineIconSize, weight: .medium))
                .frame(width: Appearance.inlineIconSize, height: Appearance.inlineIconSize)
            Text(title)
        }.accessibilityElement(children: .combine)
    }
}
