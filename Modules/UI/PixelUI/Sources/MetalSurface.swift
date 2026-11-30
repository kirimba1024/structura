import AppKit
import MetalKit
import Observation
import QuartzCore
import Synchronization

package enum MetalFrameActivity: String, Equatable, Sendable {
    case paused = "Paused"
    case onDemand = "On demand"
    case animation = "Idle"
    case interactive = "Interactive"

    package func framesPerSecond(visible: Bool, maximum: Float, active: Bool = true) -> Float {
        guard visible else { return 0 }
        switch self {
        case .paused: return 0
        case .onDemand, .animation: return min(30, maximum)
        case .interactive: return active ? maximum : min(30, maximum)
        }
    }
}

package struct MetalFrameClock {
    private var lastCallback: Double?
    private var lastPresentation: Double?

    package init() {}

    package mutating func advance(callback: Double, presentation: Double) -> (seconds: Double, requestMilliseconds: Double?) {
        guard callback.isFinite, callback > 0, presentation.isFinite, presentation > 0 else {
            self = Self()
            return (0, nil)
        }
        let seconds = lastPresentation.map { max(0, presentation - $0) } ?? 0
        let interval = lastCallback.flatMap { callback > $0 ? (callback - $0) * 1000 : nil }
        lastCallback = callback
        lastPresentation = max(lastPresentation ?? presentation, presentation)
        return (seconds, interval)
    }
}

package final class MetalFrameGate: Sendable {
    private struct State: Sendable {
        var encoding = false
        var retry = false
    }
    private let state = Mutex(State())

    package init() {}

    package func begin() -> Bool {
        state.withLock {
            guard !$0.encoding else {
                $0.retry = true
                return false
            }
            $0.encoding = true
            return true
        }
    }

    package func finish() -> Bool {
        state.withLock {
            let retry = $0.retry
            $0 = State()
            return retry
        }
    }
}

@MainActor package final class MetalSurface: NSObject, @preconcurrency CAMetalDisplayLinkDelegate {
    package let layer = CAMetalLayer()
    package private(set) var currentActivity = MetalFrameActivity.paused
    package private(set) var targetFPS: Float = 0
    package private(set) var presentationState = "Offscreen"
    package private(set) var frameSeconds = 0.0
    package private(set) var requestMilliseconds: Double?
    private weak var view: NSView?
    private var link: CAMetalDisplayLink?
    private var activity: @MainActor () -> MetalFrameActivity = { .paused }
    private var draw: @MainActor (CAMetalDisplayLink.Update) -> Void = { _ in }
    private var observers: [NSObjectProtocol] = []
    private var generation: UInt64 = 0
    private var dirty = true
    private var appliedActivity = MetalFrameActivity.paused
    private var interactiveUntil = 0.0
    private var settling: Task<Void, Never>?
    private var clock = MetalFrameClock()

    package func install(in view: NSView, device: (any MTLDevice)?, frameSlots: Int, opaque: Bool = true, framebufferOnly: Bool = true) {
        self.view = view
        view.wantsLayer = true
        view.layer?.addSublayer(layer)
        layer.device = device
        layer.pixelFormat = .bgra8Unorm_srgb
        layer.maximumDrawableCount = frameSlots
        layer.framebufferOnly = framebufferOnly
        layer.displaySyncEnabled = true
        layer.isOpaque = opaque
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull()]
    }

    package static func configureOnDemand(_ view: MTKView) {
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.isPaused = true
        view.enableSetNeedsDisplay = true
    }

    package func connect(activity: @escaping @MainActor () -> MetalFrameActivity, draw: @escaping @MainActor (CAMetalDisplayLink.Update) -> Void) {
        disconnect()
        self.activity = activity
        self.draw = draw
        guard let view, let window = view.window else { return }
        let link = CAMetalDisplayLink(metalLayer: layer)
        link.delegate = self
        link.add(to: .main, forMode: .common)
        self.link = link
        for name in [
            NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification,
            NSApplication.didHideNotification, NSApplication.didUnhideNotification,
            NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
        ] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: name.rawValue.hasPrefix("NSWindow") ? window : nil, queue: .main) {
                    [weak self] _ in
                    Task { @MainActor in self?.invalidate() }
                })
        }
        invalidate()
    }

    package func disconnect() {
        generation &+= 1
        settling?.cancel()
        settling = nil
        link?.invalidate()
        link = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        activity = { .paused }
        draw = { _ in }
        currentActivity = .paused
        targetFPS = 0
        presentationState = "Offscreen"
        clock = MetalFrameClock()
    }

    @discardableResult package func resize() -> Bool {
        guard let view else { return false }
        let scale = view.window?.backingScaleFactor ?? 1
        let size = CGSize(width: max(1, view.bounds.width * scale), height: max(1, view.bounds.height * scale))
        guard layer.frame != view.bounds || layer.contentsScale != scale || layer.drawableSize != size else { return false }
        if layer.frame != view.bounds { layer.frame = view.bounds }
        if layer.contentsScale != scale { layer.contentsScale = scale }
        if layer.drawableSize != size { layer.drawableSize = size }
        invalidate()
        return true
    }

    package func invalidate() {
        dirty = true
        refresh()
    }

    package func requestFrame() {
        guard !dirty else { return }
        dirty = true
        if currentActivity == .onDemand, targetFPS > 0 { link?.isPaused = false }
    }

    package func interact() {
        interactiveUntil = CACurrentMediaTime() + 0.25
        invalidate()
        guard settling == nil else { return }
        settling = Task { [weak self] in
            while let self, !Task.isCancelled {
                let remaining = interactiveUntil - CACurrentMediaTime()
                if remaining <= 0 { break }
                try? await Task.sleep(for: .seconds(remaining))
            }
            guard let self, !Task.isCancelled else { return }
            settling = nil
            refresh()
        }
    }

    private func refresh() {
        guard let view, let link else { return }
        generation &+= 1
        let ticket = generation
        let requested = withObservationTracking {
            activity()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                self.invalidate()
            }
        }
        appliedActivity = requested
        let visible = view.window?.occlusionState.contains(.visible) == true && !view.isHiddenOrHasHiddenAncestor && !NSApp.isHidden
        let effective = requested != .paused && CACurrentMediaTime() < interactiveUntil ? MetalFrameActivity.interactive : requested
        let maximum = Float(view.window?.screen?.maximumFramesPerSecond ?? 60)
        let active = NSApp.isActive
        let rate = effective.framesPerSecond(visible: visible, maximum: maximum, active: active)
        let presentation = !visible ? "Occluded" : active ? "Foreground" : "Background"
        if rate != targetFPS || effective != currentActivity || presentation != presentationState { clock = MetalFrameClock() }
        currentActivity = effective
        targetFPS = rate
        presentationState = presentation
        if rate > 0 {
            let latency: Float = effective == .interactive && active ? 2 : 1
            if link.preferredFrameLatency != latency { link.preferredFrameLatency = latency }
            let range = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
            let previous = link.preferredFrameRateRange
            if previous.minimum != range.minimum || previous.maximum != range.maximum || previous.preferred != range.preferred {
                link.preferredFrameRateRange = range
            }
        }
        link.isPaused = rate == 0 || effective == .onDemand && !dirty
    }

    package func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        guard let view, view.window?.occlusionState.contains(.visible) == true, !view.isHiddenOrHasHiddenAncestor, !NSApp.isHidden else {
            refresh()
            return
        }
        let timing = clock.advance(callback: CACurrentMediaTime(), presentation: update.targetPresentationTimestamp)
        frameSeconds = timing.seconds
        requestMilliseconds = timing.requestMilliseconds
        dirty = false
        draw(update)
        let current = activity()
        if current == .onDemand || current != appliedActivity { refresh() }
    }
}
