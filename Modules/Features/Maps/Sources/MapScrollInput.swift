import Meshing
import AppKit
import SwiftUI

package struct MapScrollInput: NSViewRepresentable {
    package var enabled: Bool
    package var zoomOnly = false
    package var exclusions: [CGRect] = []
    package var click: (@MainActor (CGPoint,CGSize,Int,NSEvent.ModifierFlags) -> Void)? = nil
    package let receive: @MainActor (MapScrollMotion,CGPoint,CGSize) -> Void

    package func makeNSView(context: Context) -> Control { Control() }

    package func updateNSView(_ view: Control,context: Context) {
        view.enabled = enabled
        view.zoomOnly = zoomOnly
        view.exclusions = exclusions
        view.click = click
        view.receive = receive
    }

    package static func dismantleNSView(_ view: Control,coordinator: ()) { view.detach() }

    package final class Control: NSView {
        package var enabled = false
        package var zoomOnly = false
        package var exclusions: [CGRect] = []
        package var click: (@MainActor (CGPoint,CGSize,Int,NSEvent.ModifierFlags) -> Void)?
        package var receive: (@MainActor (MapScrollMotion,CGPoint,CGSize) -> Void)?
        private var monitor: Any?
        private var pressed: CGPoint?
        package override var isFlipped: Bool { true }
        package override func hitTest(_ point: NSPoint) -> NSView? { nil }

        package override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel,.leftMouseDown,.leftMouseDragged,.leftMouseUp]) { [weak self] event in
                guard let self,enabled,!isHiddenOrHasHiddenAncestor,let window,event.window === window,
                      window.isKeyWindow,window.attachedSheet == nil else { return event }
                let point = convert(event.locationInWindow,from: nil)
                if event.type != .scrollWheel {
                    mouseEvent(event,at: CGPoint(x: point.x-bounds.minX,y: point.y-bounds.minY))
                    return event
                }
                guard accepts(CGPoint(x: point.x-bounds.minX,y: point.y-bounds.minY)),let motion = MapInteraction.scroll(SIMD2(Double(event.scrollingDeltaX),Double(event.scrollingDeltaY)),
                    precise: event.hasPreciseScrollingDeltas,zoom: zoomOnly || event.modifierFlags.contains(.command)) else { return event }
                receive?(motion,CGPoint(x: point.x-bounds.minX,y: point.y-bounds.minY),bounds.size)
                return nil
            }
        }

        package func mouseEvent(_ event: NSEvent,at point: CGPoint) {
            guard click != nil else { return }
            switch event.type {
            case .leftMouseDown:
                pressed = accepts(point) ? point : nil
            case .leftMouseDragged:
                if let pressed,hypot(point.x-pressed.x,point.y-pressed.y) >= 4 { self.pressed = nil }
            case .leftMouseUp:
                let start = pressed
                pressed = nil
                if let start,hypot(point.x-start.x,point.y-start.y) < 4,accepts(point) {
                    click?(point,bounds.size,event.clickCount,event.modifierFlags)
                }
            default: break
            }
        }

        private func accepts(_ point: CGPoint) -> Bool {
            MapInteraction.contains(point,size: bounds.size)
                && visibleRect.contains(CGPoint(x: point.x+bounds.minX,y: point.y+bounds.minY))
                && !exclusions.contains(where: { $0.contains(point) })
        }

        package func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            pressed = nil
        }
    }
    package init(enabled: Bool, zoomOnly: Bool = false, click: (@MainActor (CGPoint,CGSize,Int,NSEvent.ModifierFlags) -> Void)? = nil, exclusions: [CGRect] = [], receive: @escaping @MainActor (MapScrollMotion,CGPoint,CGSize) -> Void) {
        self.enabled = enabled
        self.zoomOnly = zoomOnly
        self.click = click
        self.exclusions = exclusions
        self.receive = receive
    }
}
