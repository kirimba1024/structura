import AppKit
import Meshing
import PixelUI
import Voxel

@MainActor final class WindowDialogs: DialogPresenter {
    typealias Completion = @MainActor (NSApplication.ModalResponse) -> Void
    typealias Presenter = @MainActor (NSWindow, @escaping Completion) -> Void
    typealias FileSelection = @MainActor (NSSavePanel) -> URL?

    weak var window: NSWindow?
    private(set) var generation: UInt64 = 0
    typealias ParentPresenter = @MainActor (NSWindow?, NSWindow, @escaping Completion) -> Void
    private let presenter: ParentPresenter?
    private var fileSelection: FileSelection?
    private var pending: Pending?

    private final class Pending {
        let id: UUID
        let sheet: NSWindow
        let continuation: CheckedContinuation<NSApplication.ModalResponse, Never>

        init(id: UUID, sheet: NSWindow, continuation: CheckedContinuation<NSApplication.ModalResponse, Never>) {
            self.id = id
            self.sheet = sheet
            self.continuation = continuation
        }
    }

    init(presenter: Presenter? = nil) {
        if let presenter { self.presenter = { _, sheet, completion in presenter(sheet, completion) } } else { self.presenter = nil }
    }

    init(parentPresenter: @escaping ParentPresenter) { presenter = parentPresenter }

    convenience init(fileSelection: @escaping FileSelection, presenter: @escaping Presenter) {
        self.init(presenter: presenter)
        self.fileSelection = fileSelection
    }

    func child() -> WindowDialogs {
        let result = presenter.map { WindowDialogs(parentPresenter: $0) } ?? WindowDialogs()
        result.window = window
        result.fileSelection = fileSelection
        return result
    }

    func selectedFile(in panel: NSSavePanel) -> URL? {
        if let fileSelection { return fileSelection(panel) }
        return panel.url
    }

    static func waitForDismissedSheets(in windows: [NSWindow], timeout: Duration = .seconds(3)) async throws -> Bool {
        try Task.checkCancellation()
        guard windows.contains(where: { $0.attachedSheet != nil }) else { return true }
        return try await SheetDismissalWait(windows: windows).wait(timeout: timeout)
    }

    func response(to alert: NSAlert) async -> NSApplication.ModalResponse {
        await response(to: alert, allowingAttachedSheet: false)
    }

    func response(to alert: NSAlert, allowingAttachedSheet: Bool) async -> NSApplication.ModalResponse {
        await present(alert.window, allowingAttachedSheet: allowingAttachedSheet) { window, completion in
            alert.beginSheetModal(for: window, completionHandler: completion)
        }
    }

    func response(to panel: NSSavePanel) async -> NSApplication.ModalResponse {
        await response(to: panel, allowingAttachedSheet: false)
    }

    func response(to panel: NSSavePanel, allowingAttachedSheet: Bool) async -> NSApplication.ModalResponse {
        await present(panel, allowingAttachedSheet: allowingAttachedSheet) { window, completion in
            panel.beginSheetModal(for: window, completionHandler: completion)
        }
    }

    func cancel() {
        generation &+= 1
        guard let pending else { return }
        if let parent = pending.sheet.sheetParent { parent.endSheet(pending.sheet, returnCode: .cancel) }
        finish(pending.id, response: .cancel)
    }

    private func present(_ sheet: NSWindow, allowingAttachedSheet: Bool, begin: Presenter) async -> NSApplication.ModalResponse {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let parent = allowingAttachedSheet ? window?.attachedSheet ?? window : window
                guard !Task.isCancelled, pending == nil, parent?.attachedSheet == nil,
                    presenter != nil || parent != nil
                else {
                    continuation.resume(returning: .cancel)
                    return
                }
                pending = Pending(id: id, sheet: sheet, continuation: continuation)
                let completion: Completion = { [self] response in finish(id, response: response) }
                if let presenter {
                    presenter(parent, sheet, completion)
                } else if let parent {
                    if parent === window {
                        if let screen = parent.screen, !parent.styleMask.contains(.fullScreen) {
                            let frame = WindowPlacement.constrained(parent.frame, to: screen.visibleFrame)
                            if frame != parent.frame { parent.setFrame(frame, display: true) }
                        }
                        parent.makeKeyAndOrderFront(nil)
                    }
                    begin(parent, completion)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if self?.pending?.id == id { self?.cancel() }
            }
        }
    }

    private func finish(_ id: UUID, response: NSApplication.ModalResponse) {
        guard let current = pending, current.id == id else { return }
        pending = nil
        current.sheet.orderOut(nil)
        current.continuation.resume(returning: response)
    }
}

@MainActor private final class SheetDismissalWait {
    private let windows: [NSWindow]
    private var observers: [NSObjectProtocol] = []
    private var continuation: CheckedContinuation<Bool, Error>?
    private var deadline: Task<Void, Never>?

    init(windows: [NSWindow]) { self.windows = windows }

    func wait(timeout: Duration) async throws -> Bool {
        let dismissed: Bool = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.continuation = continuation
                for window in windows {
                    observers.append(
                        NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: window, queue: .main) {
                            [weak self] _ in
                            Task { @MainActor [weak self] in self?.changed() }
                        })
                }
                deadline = Task { [weak self] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    self?.finish(.success(false))
                }
                changed()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) }
        }
        try Task.checkCancellation()
        return dismissed
    }

    private func changed() {
        if windows.allSatisfy({ $0.attachedSheet == nil }) { finish(.success(true)) }
    }

    private func finish(_ result: Result<Bool, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        deadline?.cancel()
        deadline = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        continuation.resume(with: result)
    }
}
