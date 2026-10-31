import SwiftUI

package struct PixelChoiceMenu<Value: Hashable>: NSViewRepresentable {
    @Binding  package var selection: Value
    package let values: [Value]
    package let label: (Value) -> String
    package let prominent: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.pixelOverlayControls) private var overlay

    package func makeCoordinator() -> Coordinator { Coordinator(selection: $selection,values: values) }

    package func makeNSView(context: Context) -> PixelPopUpButton {
        let button = PixelPopUpButton(frame: .zero,pullsDown: false)
        button.target = context.coordinator; button.action = #selector(Coordinator.choose(_:))
        button.setContentHuggingPriority(.defaultLow,for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow,for: .horizontal)
        updateNSView(button,context: context)
        return button
    }

    package func sizeThatFits(_ proposal: ProposedViewSize,nsView: PixelPopUpButton,context: Context) -> CGSize? {
        let natural = nsView.intrinsicContentSize.width
        let width = proposal.width.flatMap { $0.isFinite ? min(natural,max(0,$0)) : nil } ?? natural
        return CGSize(width: width,height: Appearance.controlHeight)
    }

    package func updateNSView(_ button: PixelPopUpButton,context: Context) {
        let selected = values.firstIndex(of: selection)
        let entries = selected == nil ? values+[selection] : values
        context.coordinator.selection = $selection
        context.coordinator.values = entries
        let titles = entries.map(label)
        if button.itemTitles != titles {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for title in titles { menu.addItem(NSMenuItem(title: title,action: nil,keyEquivalent: "")) }
            button.menu = menu
            button.invalidateIntrinsicContentSize()
        }
        for (index,item) in button.itemArray.enumerated() { item.isEnabled = index < values.count }
        button.selectItem(at: selected ?? values.count)
        button.updateCheckmark()
        button.isEnabled = enabled && !values.isEmpty
        button.overlayControls = overlay
        if button.prominent != prominent { button.prominent = prominent; button.invalidateIntrinsicContentSize() }
        button.setAccessibilityLabel(label(selection))
        button.needsDisplay = true
    }

    @MainActor  package final class Coordinator: NSObject {
        package var selection: Binding<Value>
        package var values: [Value]
        package init(selection: Binding<Value>,values: [Value]) { self.selection = selection; self.values = values }
        @objc  package func choose(_ sender: PixelPopUpButton) {
            guard sender.isEnabled,sender.selectedItem?.isEnabled == true,values.indices.contains(sender.indexOfSelectedItem) else { return }
            selection.wrappedValue = values[sender.indexOfSelectedItem]
            sender.updateCheckmark()
        }
    }
    package init(selection: Binding<Value>, values: [Value], label: @escaping (Value) -> String,prominent: Bool = false) {
        self._selection = selection
        self.values = values
        self.label = label
        self.prominent = prominent
    }
}

extension PixelChoiceMenu where Value: RawRepresentable,Value.RawValue == String {
    package init(selection: Binding<Value>,values: [Value]) {
        self.init(selection: selection,values: values,label: { $0.rawValue })
    }
}

package final class PixelPopUpButton: NSPopUpButton {
    package var overlayControls = false
    package var prominent = false
    private var titleFont: NSFont {
        if prominent { return .monospacedSystemFont(ofSize: 13.5,weight: .semibold) }
        return NSFont(name: "Monocraft",size: 13.5) ?? NSFont.monospacedSystemFont(ofSize: 12,weight: .regular)
    }
    package override var intrinsicContentSize: NSSize {
        let width = itemTitles.map { ($0 as NSString).size(withAttributes: [.font:titleFont]).width }.max() ?? 0
        return NSSize(width: max(Appearance.controlHeight,ceil(width)+32),height: Appearance.controlHeight)
    }
    package func updateCheckmark() {
        for (index,item) in itemArray.enumerated() { item.state = index == indexOfSelectedItem ? .on : .off }
    }
    package override func draw(_ dirtyRect: NSRect) {
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        defer { context?.restoreGState() }
        NSGraphicsContext.current?.cgContext.setShouldAntialias(false)
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        if !overlayControls || prominent {
            NSColor(Appearance.paper).setFill(); bounds.fill()
            NSColor(Appearance.muted).withAlphaComponent(isEnabled ? 1 : 0.4).setStroke()
            let edge = NSBezierPath(rect: bounds.insetBy(dx: 0.5,dy: 0.5)); edge.lineWidth = 1; edge.stroke()
        } else { context?.setShadow(offset: CGSize(width: 1,height: -1),blur: 1,color: NSColor.black.cgColor) }
        let ink = NSColor(overlayControls && !prominent ? Color.white : Appearance.ink).withAlphaComponent(isEnabled ? 1 : 0.45)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font:titleFont,.foregroundColor: ink,.paragraphStyle: paragraph]
        let title = titleOfSelectedItem ?? ""
        let height = ceil(title.size(withAttributes: attributes).height)
        title.draw(in: CGRect(x: 8,y: floor((bounds.height-height)/2),width: max(0,bounds.width-28),height: height),withAttributes: attributes)
        let x = bounds.maxX-12,y = bounds.midY
        let arrow = NSBezierPath(); arrow.move(to: CGPoint(x: x-3,y: y-2)); arrow.line(to: CGPoint(x: x+3,y: y-2)); arrow.line(to: CGPoint(x: x,y: y+3)); arrow.close()
        ink.setFill(); arrow.fill()
    }
}
