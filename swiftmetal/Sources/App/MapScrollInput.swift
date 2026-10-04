import AppKit
import SwiftUI

struct MapScrollInput: NSViewRepresentable {
    var enabled: Bool
    var zoomOnly = false
    let receive: @MainActor (MapScrollMotion,CGPoint,CGSize) -> Void

    func makeNSView(context: Context) -> Control { Control() }

    func updateNSView(_ view: Control,context: Context) {
        view.enabled = enabled
        view.zoomOnly = zoomOnly
        view.receive = receive
    }

    static func dismantleNSView(_ view: Control,coordinator: ()) { view.detach() }

    final class Control: NSView {
        var enabled = false
        var zoomOnly = false
        var receive: (@MainActor (MapScrollMotion,CGPoint,CGSize) -> Void)?
        private var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self,enabled,!isHiddenOrHasHiddenAncestor,let window,event.window === window,
                      window.isKeyWindow,window.attachedSheet == nil else { return event }
                let point = convert(event.locationInWindow,from: nil)
                guard bounds.contains(point),let motion = MapInteraction.scroll(SIMD2(Double(event.scrollingDeltaX),Double(event.scrollingDeltaY)),
                    precise: event.hasPreciseScrollingDeltas,zoom: zoomOnly || event.modifierFlags.contains(.command)) else { return event }
                receive?(motion,CGPoint(x: point.x-bounds.minX,y: point.y-bounds.minY),bounds.size)
                return nil
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
