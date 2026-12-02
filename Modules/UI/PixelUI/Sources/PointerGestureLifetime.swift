import AppKit

@MainActor package final class PointerGestureLifetime: NSObject {
    private static let windowEvents: [Notification.Name] = [
        NSWindow.didResignKeyNotification, NSWindow.willBeginSheetNotification, NSWindow.willCloseNotification,
    ]
    private static let applicationEvents: [Notification.Name] = [NSApplication.willResignActiveNotification, NSApplication.willTerminateNotification]

    private weak var window: NSWindow?
    private var cancel: (@MainActor () -> Void)?

    package func move(to newWindow: NSWindow?, cancel: @escaping @MainActor () -> Void) {
        guard newWindow !== window || newWindow == nil && self.cancel != nil else { return }
        let previous = self.cancel
        let center = NotificationCenter.default
        center.removeObserver(self)
        window = newWindow
        self.cancel = newWindow == nil ? nil : cancel
        if let newWindow {
            for name in Self.windowEvents {
                center.addObserver(self, selector: #selector(focusLost(_:)), name: name, object: newWindow)
            }
            for name in Self.applicationEvents {
                center.addObserver(self, selector: #selector(focusLost(_:)), name: name, object: nil)
            }
        }
        previous?()
    }

    @objc private func focusLost(_ notification: Notification) {
        cancel?()
    }
}
