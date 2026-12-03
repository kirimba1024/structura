import AppKit
import Concurrency
import Meshing
import PixelUI
import SwiftUI

package struct MapScrollInput: NSViewRepresentable {
    package typealias Selection = @MainActor (CGPoint, CGSize, NSEvent.ModifierFlags) -> (@MainActor () -> Void)?

    package enum Drag {
        case changed(CGSize)
        case ended(CGSize)
        case cancelled
    }

    package var enabled: Bool
    package var zoomOnly = false
    package var exclusions: [CGRect] = []
    package var cursor: NSCursor?
    package var click: (@MainActor (CGPoint, CGSize, Int, NSEvent.ModifierFlags) -> Void)? = nil
    package var selection: Selection? = nil
    package var pan: (@MainActor (Drag) -> Void)? = nil
    private let isCurrent: @MainActor () -> Bool
    package let receive: @MainActor (MapScrollMotion, CGPoint, CGSize) -> Void

    package func makeNSView(context: Context) -> Control { Control() }

    package func updateNSView(_ view: Control, context: Context) {
        let selectedCursor = cursor ?? (click == nil ? .openHand : .crosshair)
        let changed = view.enabled != enabled || view.exclusions != exclusions || view.mapCursor !== selectedCursor
        if !enabled || !view.isCurrent() { view.cancelPointerGesture() }
        view.enabled = enabled
        view.zoomOnly = zoomOnly
        view.exclusions = exclusions
        view.click = click
        view.selection = selection
        view.pan = pan
        view.isCurrent = isCurrent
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
        package var selection: Selection?
        package var pan: (@MainActor (Drag) -> Void)?
        package var isCurrent: @MainActor () -> Bool = { true }
        package var receive: (@MainActor (MapScrollMotion, CGPoint, CGSize) -> Void)?
        private let pointerLifetime = PointerGestureLifetime()
        private let pendingSelection = LatestTask()
        private var monitor: Any?
        private var press: (point: CGPoint, isCurrent: @MainActor () -> Bool)?
        private var dragging = false
        package var mapCursor = NSCursor.crosshair
        package override var isFlipped: Bool { true }
        package override func hitTest(_ point: NSPoint) -> NSView? { nil }

        package override func resetCursorRects() {
            super.resetCursorRects()
            guard enabled, !visibleRect.isEmpty else { return }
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

        package override func viewWillMove(toWindow newWindow: NSWindow?) {
            pointerLifetime.move(to: newWindow) { [weak self] in self?.cancelPointerGesture() }
            super.viewWillMove(toWindow: newWindow)
        }

        package override func viewDidHide() {
            super.viewDidHide()
            cancelPointerGesture()
        }

        package override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) {
                [weak self] event in
                guard let self, let window, event.window === window else { return event }
                guard enabled, !isHiddenOrHasHiddenAncestor, window.isKeyWindow, window.attachedSheet == nil, isCurrent() else {
                    cancelPointerGesture()
                    return event
                }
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
            guard click != nil || selection != nil || pan != nil else { return }
            if event.type == .leftMouseDown { cancelPointerGesture() }
            guard isCurrent(), press?.isCurrent() != false else {
                cancelPointerGesture()
                return
            }
            switch event.type {
            case .leftMouseDown:
                if accepts(point) { press = (point, isCurrent) }
            case .leftMouseDragged:
                guard let start = press?.point, dragging || !MapInteraction.isClick(from: start, to: point) else { return }
                if !dragging {
                    dragging = true
                    NSCursor.closedHand.set()
                }
                pan?(.changed(CGSize(width: point.x - start.x, height: point.y - start.y)))
            case .leftMouseUp:
                guard let start = press?.point else { return }
                press = nil
                if dragging {
                    dragging = false
                    pan?(.ended(CGSize(width: point.x - start.x, height: point.y - start.y)))
                    window?.invalidateCursorRects(for: self)
                    (accepts(point) ? mapCursor : NSCursor.arrow).set()
                } else if MapInteraction.isClick(from: start, to: point), accepts(point) {
                    if event.clickCount == 1, let selection {
                        if let accept = selection(point, bounds.size, event.modifierFlags) { deferSelection(accept) }
                    } else {
                        click?(point, bounds.size, event.clickCount, event.modifierFlags)
                    }
                }
            default: break
            }
        }

        private func deferSelection(_ accept: @escaping @MainActor () -> Void) {
            let current = isCurrent
            let deadline = ContinuousClock.now + .seconds(NSEvent.doubleClickInterval)
            pendingSelection.start { [weak self] ticket in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard let self, pendingSelection.accepts(ticket), current(), isCurrent() else { return }
                accept()
            }
        }

        package func waitForSelection() async { await pendingSelection.wait() }

        private func accepts(_ point: CGPoint) -> Bool {
            MapInteraction.contains(point, size: bounds.size)
                && visibleRect.contains(CGPoint(x: point.x + bounds.minX, y: point.y + bounds.minY))
                && !exclusions.contains(where: { $0.contains(point) })
        }

        package func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            cancelPointerGesture()
        }

        func cancelPointerGesture() {
            pendingSelection.cancel()
            press = nil
            guard dragging else { return }
            dragging = false
            pan?(.cancelled)
            window?.invalidateCursorRects(for: self)
            NSCursor.arrow.set()
        }
    }
    package init(
        enabled: Bool, zoomOnly: Bool = false, click: (@MainActor (CGPoint, CGSize, Int, NSEvent.ModifierFlags) -> Void)? = nil, selection: Selection? = nil,
        exclusions: [CGRect] = [],
        cursor: NSCursor? = nil, isCurrent: @escaping @MainActor () -> Bool = { true }, pan: (@MainActor (Drag) -> Void)? = nil,
        receive: @escaping @MainActor (MapScrollMotion, CGPoint, CGSize) -> Void
    ) {
        self.enabled = enabled
        self.zoomOnly = zoomOnly
        self.click = click
        self.selection = selection
        self.pan = pan
        self.isCurrent = isCurrent
        self.exclusions = exclusions
        self.receive = receive
        self.cursor = cursor
    }
}
