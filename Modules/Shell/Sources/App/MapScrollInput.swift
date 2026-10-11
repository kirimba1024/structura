import Voxel
import Meshing
import AppKit
import SwiftUI

struct MapScrollInput: NSViewRepresentable {
    var enabled: Bool
    var zoomOnly = false
    var click: (@MainActor (CGPoint,CGSize,Int,NSEvent.ModifierFlags) -> Void)? = nil
    let receive: @MainActor (MapScrollMotion,CGPoint,CGSize) -> Void

    func makeNSView(context: Context) -> Control { Control() }

    func updateNSView(_ view: Control,context: Context) {
        view.enabled = enabled
        view.zoomOnly = zoomOnly
        view.click = click
        view.receive = receive
    }

    static func dismantleNSView(_ view: Control,coordinator: ()) { view.detach() }

    final class Control: NSView {
        var enabled = false
        var zoomOnly = false
        var click: (@MainActor (CGPoint,CGSize,Int,NSEvent.ModifierFlags) -> Void)?
        var receive: (@MainActor (MapScrollMotion,CGPoint,CGSize) -> Void)?
        private var monitor: Any?
        private var pressed: CGPoint?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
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
                guard bounds.contains(point),let motion = MapInteraction.scroll(SIMD2(Double(event.scrollingDeltaX),Double(event.scrollingDeltaY)),
                    precise: event.hasPreciseScrollingDeltas,zoom: zoomOnly || event.modifierFlags.contains(.command)) else { return event }
                receive?(motion,CGPoint(x: point.x-bounds.minX,y: point.y-bounds.minY),bounds.size)
                return nil
            }
        }

        func mouseEvent(_ event: NSEvent,at point: CGPoint) {
            guard click != nil else { return }
            switch event.type {
            case .leftMouseDown:
                pressed = MapInteraction.contains(point,size: bounds.size) ? point : nil
            case .leftMouseDragged:
                if let pressed,hypot(point.x-pressed.x,point.y-pressed.y) >= 4 { self.pressed = nil }
            case .leftMouseUp:
                let start = pressed
                pressed = nil
                if let start,hypot(point.x-start.x,point.y-start.y) < 4,MapInteraction.contains(point,size: bounds.size) {
                    click?(point,bounds.size,event.clickCount,event.modifierFlags)
                }
            default: break
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            pressed = nil
        }
    }
}
