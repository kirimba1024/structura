import AppKit
import DataEditing
import Editing
import Observation
import SwiftUI

@Observable @MainActor final class EditorHistoryContext: EditorHistoryReadiness {
    @ObservationIgnored private weak var session: DocumentSession?
    @ObservationIgnored private weak var editing: EditingSession?
    private var sourceReads = 0

    var isPending: Bool {
        sourceReads > 0 || session?.dataWork.accepting == true || session?.entityTransform.running == true || session?.players.busy == true
            || session?.players.inputBusy == true || editing?.objectModel.dataInput.inputBusy == true
    }

    init(session: DocumentSession, editing: EditingSession) {
        self.session = session
        self.editing = editing
        editing.historyReadiness = self
    }

    func beginSourceRead() { sourceReads += 1 }
    func endSourceRead() { sourceReads = max(0, sourceReads - 1) }
}

struct EditorHistoryInput: NSViewRepresentable {
    let session: DocumentSession

    final class InputView: NSView {
        weak var session: DocumentSession?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor final class Coordinator {
        var monitor: Any?

        @discardableResult func receive(_ event: NSEvent, in view: InputView) -> Bool {
            guard view.session != nil, let window = view.window, event.window === window, event.type == .keyDown,
                event.modifierFlags.intersection([.command, .control, .option]) == .command,
                event.keyCode == ViewportKey.z || event.charactersIgnoringModifiers?.lowercased() == "z",
                let text = window.firstResponder as? NSTextView
            else { return false }
            (event.modifierFlags.contains(.shift) ? NativeTextUndo.redo : .undo).perform(in: text)
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        view.session = session
        let coordinator = context.coordinator
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view, weak coordinator] event in
            let consumed = MainActor.assumeIsolated {
                guard let view else { return false }
                return coordinator?.receive(event, in: view) == true
            }
            return consumed ? nil : event
        }
        return view
    }
    func updateNSView(_ view: InputView, context: Context) { view.session = session }
    static func dismantleNSView(_ view: InputView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        view.session = nil
    }
}
