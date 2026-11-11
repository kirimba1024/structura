import AppKit
import Meshing
import SwiftUI

package struct MapScrollInput: NSViewRepresentable {
    package var enabled: Bool
    package var zoomOnly = false
    package var exclusions: [CGRect] = []
    package var cursor: NSCursor?
    package var click: (@MainActor (CGPoint, CGSize, Int, NSEvent.ModifierFlags) -> Void)? = nil
    package let receive: @MainActor (MapScrollMotion, CGPoint, CGSize) -> Void

    package func makeNSView(context: Context) -> Control { Control() }

    package func updateNSView(_ view: Control, context: Context) {
        let selectedCursor = cursor ?? (click == nil ? .openHand : .crosshair)
        let changed = view.enabled != enabled || view.exclusions != exclusions || view.mapCursor !== selectedCursor
        view.enabled = enabled
        view.zoomOnly = zoomOnly
        view.exclusions = exclusions
        view.click = click
        view.receive = receive
        view.mapCursor = selectedCursor
        if changed { view.window?.invalidateCursorRects(for: view) }
    }

    package static func dismantleNSView(_ view: Control, coordinator: ()) { view.detach() }

    package final class Control: NSView {
        package var enabled = false
        package var zoomOnly = false
        package var exclusions: [CGRect] = []
        package var click: (@MainActor (CGPoint, CGSize, Int, NSEvent.ModifierFlags) -> Void)?
        package var receive: (@MainActor (MapScrollMotion, CGPoint, CGSize) -> Void)?
        private var monitor: Any?
        private var pressed: CGPoint?
        private var dragging = false
        package var mapCursor = NSCursor.crosshair
        package override var isFlipped: Bool { true }
        package override func hitTest(_ point: NSPoint) -> NSView? { nil }

        package override func resetCursorRects() {
            super.resetCursorRects()
            guard enabled, !visibleRect.isEmpty else { return }
            if dragging, NSEvent.pressedMouseButtons & 1 == 0 { dragging = false }
            var regions = [visibleRect]
            for exclusion in exclusions {
                let cut = exclusion.offsetBy(dx: bounds.minX, dy: bounds.minY)
                regions = regions.flatMap { rect -> [CGRect] in
                    let overlap = rect.intersection(cut)
                    guard !overlap.isNull else { return [rect] }
                    return [
                        CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: overlap.minY - rect.minY),
                        CGRect(x: rect.minX, y: overlap.maxY, width: rect.width, height: rect.maxY - overlap.maxY),
                        CGRect(x: rect.minX, y: overlap.minY, width: overlap.minX - rect.minX, height: overlap.height),
                        CGRect(x: overlap.maxX, y: overlap.minY, width: rect.maxX - overlap.maxX, height: overlap.height),
                    ]
                    .filter { $0.width > 0 && $0.height > 0 }
                }
            }
            for rect in regions { addCursorRect(rect, cursor: dragging ? .closedHand : mapCursor) }
        }

        package override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) {
                [weak self] event in
                guard let self, enabled, !isHiddenOrHasHiddenAncestor, let window, event.window === window,
                    window.isKeyWindow, window.attachedSheet == nil
                else { return event }
                let point = convert(event.locationInWindow, from: nil)
                if event.type == .magnify {
                    guard accepts(CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY)) else { return event }
                    if let motion = MapInteraction.magnify(Double(event.magnification)) {
                        receive?(motion, CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY), bounds.size)
                    }
                    return nil
                }
                if event.type != .scrollWheel {
                    mouseEvent(event, at: CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY))
                    return event
                }
                guard accepts(CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY)) else { return event }
                let momentum = !event.momentumPhase.isEmpty
                guard
                    let motion = MapInteraction.scroll(
                        SIMD2(Double(event.scrollingDeltaX), Double(event.scrollingDeltaY)),
                        precise: event.hasPreciseScrollingDeltas, zoom: zoomOnly || event.modifierFlags.contains(.command), momentum: momentum)
                else { return momentum ? nil : event }
                receive?(motion, CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY), bounds.size)
                return nil
            }
        }

        package func mouseEvent(_ event: NSEvent, at point: CGPoint) {
            guard click != nil else { return }
            switch event.type {
            case .leftMouseDown:
                pressed = accepts(point) ? point : nil
                dragging = false
            case .leftMouseDragged:
                if let pressed, hypot(point.x - pressed.x, point.y - pressed.y) >= 4 {
                    self.pressed = nil
                    dragging = true
                }
                if dragging { NSCursor.closedHand.set() }
            case .leftMouseUp:
                let start = pressed
                pressed = nil
                if dragging {
                    dragging = false
                    window?.invalidateCursorRects(for: self)
                    (accepts(point) ? mapCursor : NSCursor.arrow).set()
                }
                if let start, hypot(point.x - start.x, point.y - start.y) < 4, accepts(point) {
                    click?(point, bounds.size, event.clickCount, event.modifierFlags)
                }
            default: break
            }
        }

        private func accepts(_ point: CGPoint) -> Bool {
            MapInteraction.contains(point, size: bounds.size)
                && visibleRect.contains(CGPoint(x: point.x + bounds.minX, y: point.y + bounds.minY))
                && !exclusions.contains(where: { $0.contains(point) })
        }

        package func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            pressed = nil
            if dragging { NSCursor.arrow.set() }
            dragging = false
        }
    }
    package init(
        enabled: Bool, zoomOnly: Bool = false, click: (@MainActor (CGPoint, CGSize, Int, NSEvent.ModifierFlags) -> Void)? = nil, exclusions: [CGRect] = [],
        cursor: NSCursor? = nil, receive: @escaping @MainActor (MapScrollMotion, CGPoint, CGSize) -> Void
    ) {
        self.enabled = enabled
        self.zoomOnly = zoomOnly
        self.click = click
        self.exclusions = exclusions
        self.receive = receive
        self.cursor = cursor
    }
}
