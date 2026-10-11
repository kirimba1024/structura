import AppKit

@MainActor package protocol DialogPresenter: AnyObject {
    var generation: UInt64 { get }
    func response(to alert: NSAlert) async -> NSApplication.ModalResponse
    func response(to panel: NSSavePanel) async -> NSApplication.ModalResponse
    func cancel()
}
