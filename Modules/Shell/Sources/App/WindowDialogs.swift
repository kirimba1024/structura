import PixelUI
import Voxel
import Meshing
import AppKit

@MainActor final class WindowDialogs: DialogPresenter {
    typealias Completion = @MainActor (NSApplication.ModalResponse) -> Void
    typealias Presenter = @MainActor (NSWindow,@escaping Completion) -> Void

    weak var window: NSWindow?
    private(set) var generation: UInt64 = 0
    private let presenter: Presenter?
    private var pending: Pending?

    private final class Pending {
        let id: UUID
        let sheet: NSWindow
        let continuation: CheckedContinuation<NSApplication.ModalResponse,Never>

        init(id: UUID,sheet: NSWindow,continuation: CheckedContinuation<NSApplication.ModalResponse,Never>) {
            self.id = id; self.sheet = sheet; self.continuation = continuation
        }
    }

    init(presenter: Presenter? = nil) { self.presenter = presenter }

    func response(to alert: NSAlert) async -> NSApplication.ModalResponse {
        await present(alert.window) { window,completion in
            alert.beginSheetModal(for: window,completionHandler: completion)
        }
    }

    func response(to panel: NSSavePanel) async -> NSApplication.ModalResponse {
        await present(panel) { window,completion in
            panel.beginSheetModal(for: window,completionHandler: completion)
        }
    }

    func cancel() {
        generation &+= 1
        guard let pending else { return }
        if let parent = pending.sheet.sheetParent { parent.endSheet(pending.sheet,returnCode: .cancel) }
        finish(pending.id,response: .cancel)
    }

    private func present(_ sheet: NSWindow,begin: Presenter) async -> NSApplication.ModalResponse {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled,pending == nil,window?.attachedSheet == nil,
                      presenter != nil || window != nil else { continuation.resume(returning: .cancel); return }
                pending = Pending(id: id,sheet: sheet,continuation: continuation)
                let completion: Completion = { [self] response in finish(id,response: response) }
                if let presenter { presenter(sheet,completion) }
                else if let window {
                    if let screen = window.screen,!window.styleMask.contains(.fullScreen) {
                        let frame = WindowPlacement.constrained(window.frame,to: screen.visibleFrame)
                        if frame != window.frame { window.setFrame(frame,display: true) }
                    }
                    window.makeKeyAndOrderFront(nil)
                    begin(window,completion)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if self?.pending?.id == id { self?.cancel() }
            }
        }
    }

    private func finish(_ id: UUID,response: NSApplication.ModalResponse) {
        guard let current = pending,current.id == id else { return }
        pending = nil
        current.sheet.orderOut(nil)
        current.continuation.resume(returning: response)
    }
}
