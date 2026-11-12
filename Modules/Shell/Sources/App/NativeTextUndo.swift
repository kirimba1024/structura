import AppKit

@MainActor enum NativeTextUndo {
    case undo, redo

    @MainActor private final class ChangeNotification {
        var received = false
    }

    private var verb: String { self == .undo ? "Undo" : "Redo" }
    private var key: String { self == .undo ? "z" : "Z" }
    private var shortcut: String { self == .undo ? "⌘Z" : "⇧⌘Z" }

    func title(in text: NSTextView) -> String {
        let name = self == .undo ? text.undoManager?.undoActionName : text.undoManager?.redoActionName
        guard let name, !name.isEmpty else { return verb }
        return "\(verb) \(name)"
    }

    private func availability(in text: NSTextView?) -> (enabled: Bool, reason: String?) {
        guard let text, let window = text.window, window.isKeyWindow, window.firstResponder === text else {
            return (false, "Focus this text field again")
        }
        let available = self == .undo ? text.undoManager?.canUndo : text.undoManager?.canRedo
        guard available == true else { return (false, "Nothing to \(verb.lowercased()) in this text field") }
        return (true, nil)
    }

    @discardableResult func perform(in text: NSTextView) -> Bool {
        guard availability(in: text).enabled, let manager = text.undoManager else { return false }
        let before = text.string
        let notification = ChangeNotification()
        let observer = NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: text, queue: nil) { _ in
            MainActor.assumeIsolated { notification.received = true }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        if self == .undo { manager.undo() } else { manager.redo() }
        if !notification.received, !text.string.utf8.elementsEqual(before.utf8) { text.didChangeText() }
        return true
    }

    func menuItem(in text: NSTextView) -> NSMenuItem {
        let explanation = self == .undo ? "Undo the last change in the focused text field." : "Restore the last text change you undid in this field."
        return CommandMenuItem(
            title: title(in: text), key: key, hint: "\(title(in: text)) · \(shortcut)\n\(explanation)",
            availability: { [weak text] in self.availability(in: text) },
            action: { [weak text] in if let text { self.perform(in: text) } })
    }
}
