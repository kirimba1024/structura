import AppKit
import SwiftUI

private struct HoverHintsEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    fileprivate var hoverHintsEnabled: Bool {
        get { self[HoverHintsEnabledKey.self] }
        set { self[HoverHintsEnabledKey.self] = newValue }
    }
}

@MainActor package final class HoverHintTarget: NSView {
    package fileprivate(set) var enabled = true
    package override var isFlipped: Bool { true }
    package override var visibleRect: NSRect { super.visibleRect.intersection(bounds) }
    package override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct HoverHintArea: NSViewRepresentable {
    let text: String
    @Environment(\.hoverHintsEnabled) private var enabled

    func makeNSView(context: Context) -> HoverHintTarget { HoverHintTarget() }

    func updateNSView(_ view: HoverHintTarget, context: Context) {
        view.enabled = enabled
        let help = text.isEmpty ? nil : text
        let tooltip = enabled ? help : nil
        if view.toolTip != tooltip { view.toolTip = tooltip }
        if view.accessibilityHelp() != help { view.setAccessibilityHelp(help) }
    }

    static func dismantleNSView(_ view: HoverHintTarget, coordinator: ()) {
        view.enabled = false
        view.toolTip = nil
        view.setAccessibilityHelp(nil)
    }
}

private struct HintPopoverModifier<PopoverContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let attachmentAnchor: PopoverAttachmentAnchor
    let arrowEdge: Edge
    let popoverContent: () -> PopoverContent

    func body(content: Content) -> some View {
        content.popover(isPresented: $isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) {
            popoverContent().environment(\.pixelOverlayControls, false).hoverHints()
        }
    }
}

private struct HoverHintModifier: ViewModifier {
    let text: String
    @Environment(\.controlDisabledReason) private var disabledReason

    func body(content: Content) -> some View {
        let explanation = text.isEmpty ? "" : text + (disabledReason.map { "\nUnavailable: " + $0 } ?? "")
        content.background(HoverHintArea(text: explanation)).accessibilityHint(explanation)
    }
}

extension View {
    package func hoverHintsEnabled(_ enabled: Bool) -> some View { environment(\.hoverHintsEnabled, enabled) }
    package func hoverHint(_ text: String) -> some View { modifier(HoverHintModifier(text: text)) }
    package func hoverHints() -> some View { self }
    package func hintPopover<Content: View>(
        isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge = .top,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        modifier(HintPopoverModifier(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge, popoverContent: content))
    }
}
