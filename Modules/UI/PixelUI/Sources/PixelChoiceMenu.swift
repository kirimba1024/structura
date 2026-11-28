import SwiftUI

package struct PixelChoiceMenu<Value: Hashable>: NSViewRepresentable {
    @Binding package var selection: Value
    package let values: [Value]
    package let label: (Value) -> String
    package let title: String?
    package let prominent: Bool
    package let expands: Bool
    private let icon: CommandIcon?
    @Environment(\.isEnabled) private var enabled

    package func makeCoordinator() -> Coordinator { Coordinator(selection: $selection, values: values) }

    package func makeNSView(context: Context) -> PixelPopUpButton {
        let button = PixelPopUpButton(frame: .zero, pullsDown: false)
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .arrowAtBottom
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        button.bezelStyle = .rounded
        button.controlSize = .regular
        button.isBordered = true
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        updateNSView(button, context: context)
        return button
    }

    package func sizeThatFits(_ proposal: ProposedViewSize, nsView: PixelPopUpButton, context: Context) -> CGSize? {
        if icon != nil { return nsView.intrinsicContentSize }
        let natural = nsView.intrinsicContentSize.width
        let chosen = nsView.width(fitting: [nsView.titleOfSelectedItem ?? ""])
        let width =
            proposal.width.flatMap { proposed -> CGFloat? in
                guard proposed.isFinite else { return nil }
                return expands ? max(chosen, proposed) : min(natural, max(chosen, proposed))
            } ?? natural
        return CGSize(width: width, height: Appearance.controlHeight)
    }

    package func updateNSView(_ button: PixelPopUpButton, context: Context) {
        let selected = values.firstIndex(of: selection)
        let entries = selected == nil ? values + [selection] : values
        context.coordinator.selection = $selection
        context.coordinator.values = entries
        let titles = entries.map(label)
        if button.itemTitles != titles {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for title in titles { menu.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: "")) }
            button.menu = menu
            button.invalidateIntrinsicContentSize()
        }
        for (index, item) in button.itemArray.enumerated() { item.isEnabled = index < values.count }
        let index = selected ?? values.count
        if button.indexOfSelectedItem != index { button.selectItem(at: index) }
        button.updateCheckmark()
        button.displayIcon = icon
        button.isEnabled = enabled && !values.isEmpty
        if button.prominent != prominent {
            button.prominent = prominent
            button.invalidateIntrinsicContentSize()
        }
        let font = NSFont.systemFont(ofSize: Appearance.bodySize, weight: prominent ? .semibold : .regular)
        if button.font != font { button.font = font }
        let name = title ?? label(selection)
        if button.accessibilityLabel() != name { button.setAccessibilityLabel(name) }
    }

    @MainActor package final class Coordinator: NSObject {
        package var selection: Binding<Value>
        package var values: [Value]
        package init(selection: Binding<Value>, values: [Value]) {
            self.selection = selection
            self.values = values
        }
        @objc package func choose(_ sender: PixelPopUpButton) {
            guard sender.isEnabled, sender.selectedItem?.isEnabled == true, values.indices.contains(sender.indexOfSelectedItem) else { return }
            selection.wrappedValue = values[sender.indexOfSelectedItem]
            sender.updateCheckmark()
        }
    }
    package init(
        selection: Binding<Value>, values: [Value], label: @escaping (Value) -> String,
        title: String? = nil, prominent: Bool = false, expands: Bool = false, icon: CommandIcon? = nil
    ) {
        self._selection = selection
        self.values = values
        self.label = label
        self.title = title
        self.prominent = prominent
        self.expands = expands
        self.icon = icon
    }
}

extension PixelChoiceMenu where Value: RawRepresentable, Value.RawValue == String {
    package init(selection: Binding<Value>, values: [Value]) {
        self.init(selection: selection, values: values, label: { $0.rawValue })
    }
}

package final class PixelPopUpButton: NSPopUpButton {
    package var prominent = false

    fileprivate var displayIcon: CommandIcon? {
        didSet {
            guard displayIcon != oldValue, let cell = cell as? NSPopUpButtonCell else { return }
            cell.usesItemFromMenu = displayIcon == nil
            cell.arrowPosition = displayIcon == nil ? .arrowAtBottom : .noArrow
            isBordered = displayIcon == nil
            imagePosition = displayIcon == nil ? .imageLeft : .imageOnly
            if let displayIcon {
                let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
                let image = displayIcon.menuImage()
                image?.size = NSSize(width: Appearance.iconSize, height: Appearance.iconSize)
                item.image = image
                cell.menuItem = item
            } else {
                cell.synchronizeTitleAndSelectedItem()
            }
            invalidateIntrinsicContentSize()
        }
    }
    package override var intrinsicContentSize: NSSize {
        let side = Appearance.controlHeight
        let width = displayIcon == nil ? max(side, super.intrinsicContentSize.width) : side
        return NSSize(width: width, height: side)
    }
    package override var alignmentRectInsets: NSEdgeInsets {
        displayIcon == nil ? super.alignmentRectInsets : NSEdgeInsets()
    }
    package func width(fitting titles: [String]) -> CGFloat {
        guard let measurement = cell?.copy() as? NSPopUpButtonCell else { return intrinsicContentSize.width }
        let menu = NSMenu()
        for title in titles { menu.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: "")) }
        measurement.menu = menu
        return max(Appearance.controlHeight, measurement.cellSize.width)
    }
    package func updateCheckmark() {
        for (index, item) in itemArray.enumerated() {
            let state: NSControl.StateValue = index == indexOfSelectedItem ? .on : .off
            if item.state != state { item.state = state }
        }
    }
}
