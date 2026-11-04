import AppKit
import SwiftUI

@MainActor @Observable package final class HoverHintPresenter {
    package init() {}
    package struct Hint: Equatable {
        package let text: String
        package let rect: CGRect
    }
    package private(set) var hint: Hint?
    private weak var target: HoverHintTarget?
    private var pointer: NSPoint?
    private var targetRect: CGRect?
    fileprivate weak var host: NSView?
    private var pending: Task<Void, Never>?
    private let targets = NSHashTable<HoverHintTarget>.weakObjects()

    fileprivate func register(_ view: HoverHintTarget) { targets.add(view) }
    fileprivate func unregister(_ view: HoverHintTarget) {
        targets.remove(view)
        leave(view)
    }

    fileprivate func enter(_ entered: HoverHintTarget, at point: NSPoint) {
        guard let host, entered.window === host.window else { return }
        pointer = point
        let visible = targets.allObjects.filter { view in
            view.enabled && view.window === host.window && !view.isHiddenOrHasHiddenAncestor && !view.text.isEmpty
                && view.visibleRect.contains(view.convert(point, from: nil))
        }
        guard
            let view = visible.min(by: { a, b in
                if a.priority != b.priority { return a.priority > b.priority }
                let areaA = a.visibleRect.width * a.visibleRect.height
                let areaB = b.visibleRect.width * b.visibleRect.height
                if areaA != areaB { return areaA < areaB }
                if a === entered || b === entered { return a === entered }
                return a === target
            })
        else {
            dismiss()
            return
        }
        guard target !== view else {
            validate(view)
            return
        }
        pending?.cancel()
        hint = nil
        target = view
        targetRect = view.convert(view.visibleRect, to: nil)
        let deadline = ContinuousClock.now + Duration.milliseconds(300)
        pending = Task { [weak self, weak view] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard let self, let view, target === view else { return }
            refresh(view)
        }
    }

    fileprivate func refresh(_ view: HoverHintTarget) {
        guard target === view else { return }
        guard valid(view), let host else {
            dismiss()
            return
        }
        hint = Hint(text: view.text, rect: view.convert(view.visibleRect, to: host))
    }

    fileprivate func validate(_ view: HoverHintTarget) {
        guard target === view else { return }
        if !valid(view) { dismiss() }
    }

    private func valid(_ view: HoverHintTarget) -> Bool {
        guard view.enabled, let host, view.window === host.window, !view.isHiddenOrHasHiddenAncestor,
            !view.text.isEmpty, let pointer, let targetRect,
            targetRect == view.convert(view.visibleRect, to: nil)
        else { return false }
        return view.visibleRect.contains(view.convert(pointer, from: nil))
    }

    fileprivate func move(at point: NSPoint, in window: NSWindow?) {
        guard let target else { return }
        pointer = point
        guard window === host?.window else {
            dismiss()
            return
        }
        validate(target)
    }

    fileprivate func leave(_ view: HoverHintTarget) {
        guard target === view else { return }
        dismiss()
    }

    fileprivate func dismiss() {
        pending?.cancel()
        pending = nil
        target = nil
        pointer = nil
        targetRect = nil
        hint = nil
    }
}

private struct HoverHintKey: EnvironmentKey {
    static let defaultValue: HoverHintPresenter? = nil
}

private struct HoverHintsEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    fileprivate var hoverHintPresenter: HoverHintPresenter? {
        get { self[HoverHintKey.self] }
        set { self[HoverHintKey.self] = newValue }
    }
    fileprivate var hoverHintsEnabled: Bool {
        get { self[HoverHintsEnabledKey.self] }
        set { self[HoverHintsEnabledKey.self] = newValue }
    }
}

@MainActor package final class HoverHintTarget: NSView {
    package fileprivate(set) var enabled = true
    fileprivate var text = ""
    fileprivate var priority = 0
    fileprivate weak var presenter: HoverHintPresenter?
    private var tracking: NSTrackingArea?
    package override var isFlipped: Bool { true }
    package override var visibleRect: NSRect { super.visibleRect.intersection(bounds) }
    package override var frame: NSRect { didSet { presenter?.validate(self) } }
    package override var bounds: NSRect { didSet { presenter?.validate(self) } }
    package override func hitTest(_ point: NSPoint) -> NSView? { nil }
    package override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        presenter?.validate(self)
    }
    fileprivate func updateFallback() {
        let fallback = !enabled || presenter?.host.map { $0.window === window } == true ? nil : text
        if toolTip != fallback { toolTip = fallback }
    }
    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateFallback()
        presenter?.validate(self)
    }
    package override func mouseEntered(with event: NSEvent) {
        updateFallback()
        presenter?.enter(self, at: event.locationInWindow)
    }
    package override func mouseMoved(with event: NSEvent) {
        updateFallback()
        presenter?.enter(self, at: event.locationInWindow)
    }
    package override func mouseExited(with event: NSEvent) { presenter?.leave(self) }
    package override func mouseDown(with event: NSEvent) {
        presenter?.leave(self)
        super.mouseDown(with: event)
    }
}

private struct HoverHintArea: NSViewRepresentable {
    let text: String
    let priority: Int
    @Environment(\.hoverHintPresenter) private var presenter
    @Environment(\.hoverHintsEnabled) private var enabled
    func makeNSView(context: Context) -> HoverHintTarget { HoverHintTarget() }
    func updateNSView(_ view: HoverHintTarget, context: Context) {
        if view.presenter !== presenter { view.presenter?.unregister(view) }
        view.presenter = presenter
        view.enabled = enabled
        view.priority = priority
        if enabled { presenter?.register(view) } else { presenter?.unregister(view) }
        if view.text != text {
            presenter?.leave(view)
            view.text = text
            view.setAccessibilityHelp(text)
        }
        presenter?.validate(view)
        view.updateFallback()
    }
    static func dismantleNSView(_ view: HoverHintTarget, coordinator: ()) { view.presenter?.unregister(view) }
}

private struct HoverHintHost: NSViewRepresentable {
    let presenter: HoverHintPresenter
    final class Coordinator {
        var monitor: Any?
        var notifications: [Any] = []
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = HoverHintTarget()
        presenter.host = view
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .mouseMoved, .mouseExited, .leftMouseDragged, .rightMouseDragged, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel,
        ]) { [weak presenter] event in
            if event.type == .mouseMoved { presenter?.move(at: event.locationInWindow, in: event.window) } else { presenter?.dismiss() }
            return event
        }
        for name in [NSWindow.didResignKeyNotification, NSApplication.willResignActiveNotification] {
            context.coordinator.notifications.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak presenter] _ in
                    Task { @MainActor in presenter?.dismiss() }
                })
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        for token in coordinator.notifications { NotificationCenter.default.removeObserver(token) }
    }
}

private struct HoverHintScope: ViewModifier {
    @State private var presenter = HoverHintPresenter()
    init(presenter: HoverHintPresenter? = nil) {
        if let presenter { _presenter = State(initialValue: presenter) }
    }
    func body(content: Content) -> some View {
        content.environment(\.hoverHintPresenter, presenter)
            .background(HoverHintHost(presenter: presenter))
            .overlay(alignment: .topLeading) {
                if let hint = presenter.hint {
                    let parts = hint.text.split(separator: "\n", maxSplits: 1).map(String.init)
                    HoverHintPlacement(target: hint.rect) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(parts.first ?? "").font(Appearance.body)
                            if parts.count > 1 { Text(parts[1]).font(Appearance.note) }
                        }.foregroundStyle(Appearance.ink).padding(10).background(Appearance.input)
                            .border(Appearance.muted).shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                            .accessibilityElement(children: .combine)
                    }.allowsHitTesting(false)
                }
            }
    }
}

private struct HoverHintPlacement: Layout {
    let target: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let width = min(card.sizeThatFits(.unspecified).width, 300, max(1, bounds.width - 16))
        let size = card.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let x = max(8, min(bounds.width - size.width - 8, target.midX - size.width / 2))
        let y = target.maxY + size.height + 8 <= bounds.height ? target.maxY + 8 : max(8, target.minY - size.height - 8)
        card.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(width: width, height: size.height))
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
    let priority: Int
    @Environment(\.controlDisabledReason) private var disabledReason

    func body(content: Content) -> some View {
        let explanation = text.isEmpty ? "" : text + (disabledReason.map { "\nUnavailable: " + $0 } ?? "")
        content.background(HoverHintArea(text: explanation, priority: priority)).accessibilityHint(explanation)
    }
}

extension View {
    package func hoverHintsEnabled(_ enabled: Bool) -> some View { environment(\.hoverHintsEnabled, enabled) }
    package func hoverHint(_ text: String, priority: Int = 0) -> some View { modifier(HoverHintModifier(text: text, priority: priority)) }
    package func hoverHints() -> some View { modifier(HoverHintScope()) }
    package func hoverHints(using presenter: HoverHintPresenter) -> some View { modifier(HoverHintScope(presenter: presenter)) }
    package func hintPopover<Content: View>(
        isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge = .top,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        modifier(HintPopoverModifier(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge, popoverContent: content))
    }
}
