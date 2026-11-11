import AppKit
import Atlas
import Batch
import Concurrency
import Diagnostics
import Meshing
import PixelUI
import SwiftUI
import Voxel

@MainActor final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private(set) var session: DocumentSession
    private var window: NSWindow?
    private var menus: ApplicationMenu?
    init(session: DocumentSession) {
        self.session = session
        super.init()
        session.exit.returnToMainMenu = { [weak self] in await self?.showMainMenu() }
    }

    convenience init(options: LaunchOptions, preferences: WorkspacePreferences? = nil) {
        self.init(
            session: DocumentSession(
                options: options, preferences: preferences ?? WorkspacePreferences(defaults: .standard),
                issues: IssueLog(directory: options.diagnosticsDirectory, mode: options.diagnostics)))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
            defer: false)
        window.title = "Structura"
        window.minSize = NSSize(width: Appearance.minimumWorkspaceWidth, height: 480)
        session.dialogs.window = window
        let host = NSHostingView(rootView: WorkshopContainer(session: session))
        host.sizingOptions = []
        window.contentView = host
        window.delegate = self
        if let screen = NSScreen.main {
            window.minSize.width = min(window.minSize.width, screen.visibleFrame.width - 24)
            window.maxSize = screen.visibleFrame.insetBy(dx: 8, dy: 8).size
            window.setFrame(WindowPlacement.initialFrame(visibleFrame: screen.visibleFrame), display: false)
        }
        window.makeKeyAndOrderFront(nil)
        self.window = window

        menus = ApplicationMenu(session: session)
        NSApplication.shared.mainMenu = menus?.root
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let world = session.options.world { session.open(world) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session.exit.closed else {
            session.exit.request()
            return .terminateCancel
        }
        return .terminateNow
    }
    func windowDidResignKey(_ notification: Notification) { Task { session.releaseInput() } }
    func windowDidChangeScreen(_ notification: Notification) {
        guard let window, let screen = window.screen, !window.styleMask.contains(.fullScreen) else { return }
        window.minSize = NSSize(width: min(Appearance.minimumWorkspaceWidth, screen.visibleFrame.width - 16), height: min(480, screen.visibleFrame.height - 16))
        window.maxSize = screen.visibleFrame.insetBy(dx: 8, dy: 8).size
        window.setFrame(WindowPlacement.constrained(window.frame, to: screen.visibleFrame), display: true)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !session.returnToParentWorkspace() { session.exit.request() }
        return false
    }

    private func showMainMenu() async {
        let previous = session
        await previous.shutdown()
        guard session === previous else { return }
        let session = DocumentSession(options: previous.options, preferences: previous.preferences, issues: previous.issues)
        self.session = session
        session.exit.returnToMainMenu = { [weak self] in await self?.showMainMenu() }
        guard let window else { return }
        session.dialogs.window = window
        let host = NSHostingView(rootView: WorkshopContainer(session: session))
        host.sizingOptions = []
        window.contentView = host
        window.title = "Structura"
        menus = ApplicationMenu(session: session)
        NSApplication.shared.mainMenu = menus?.root
    }

}

public enum Launcher {
    @MainActor public static func main() {
        do {
            if CommandLine.arguments.dropFirst().first == "--atlas-worker" {
                guard CommandLine.arguments.count == 3 else { throw CocoaError(.fileReadInvalidFileName) }
                let file = URL(fileURLWithPath: CommandLine.arguments[2])
                Task.detached(priority: .background) { exit(await WorldAtlasWorker.run(requestFile: file)) }
                dispatchMain()
            }
            let options = try LaunchOptions()
            WorkScheduler.shared.configure(options.diagnostics, profile: DiagnosticLogging.profile)
            if let batch = options.batch {
                Task {
                    do {
                        let report = try await NativeBatch.run(batch)
                        FileHandle.standardOutput.write(Data((report + "\n").utf8))
                        exit(0)
                    } catch {
                        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                        exit(1)
                    }
                }
                dispatchMain()
            }

            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            let delegate = ApplicationDelegate(options: options)
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}
