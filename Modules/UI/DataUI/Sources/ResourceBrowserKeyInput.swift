import AppKit
import SwiftUI

struct ResourceBrowserKeyInput: NSViewRepresentable {
    let handle: (NSEvent) -> Bool

    func makeNSView(context: Context) -> ResourceBrowserKeyView { ResourceBrowserKeyView() }

    func updateNSView(_ view: ResourceBrowserKeyView, context: Context) { view.handle = handle }

    static func dismantleNSView(_ view: ResourceBrowserKeyView, coordinator: ()) {
        view.stop()
        view.handle = nil
    }
}

@MainActor final class ResourceBrowserKeyView: NSView {
    var handle: ((NSEvent) -> Bool)?
    private(set) var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        if window != nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                self?.route(event) == true ? nil : event
            }
        }
    }

    func route(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, !isHiddenOrHasHiddenAncestor, bounds.width > 0, bounds.height > 0 else { return false }
        if event.type == .leftMouseDown {
            guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
            return handle?(event) == true
        }
        guard event.type == .keyDown, var target = window.firstResponder as? NSView else { return false }
        if let editor = target as? NSTextView {
            guard !editor.hasMarkedText() else { return false }
            if let field = editor.delegate as? NSView { target = field }
        }
        guard target.window === window else { return false }
        let rect = convert(target.bounds, from: target)
        guard bounds.contains(CGPoint(x: rect.midX, y: rect.midY)) else { return false }
        return handle?(event) == true
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
