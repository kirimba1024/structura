import AppKit
import SwiftUI
import CoreText

@MainActor final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let session: EditorSession
    private var window: NSWindow?
    private var menus: ApplicationMenu?
    private let launchesInterface: Bool
    init(options: LaunchOptions,launchesInterface: Bool) {
        self.launchesInterface = launchesInterface
        let persistent = launchesInterface && !options.smoke
        let preferences = WorkspacePreferences(defaults: persistent ? .standard : nil)
        let directory = persistent ? options.draftDirectory.deletingLastPathComponent().appendingPathComponent("Logs") : nil
        session = EditorSession(options: options,preferences: preferences,issues: IssueLog(directory: directory,mode: options.diagnostics))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard launchesInterface else { return }
        if let font = Bundle.main.url(forResource: "Monocraft",withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL,.process,nil) }
        let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1200,height: 800),styleMask: [.titled,.closable,.miniaturizable,.resizable],backing: .buffered,defer: false)
        window.title = "Structura"; window.minSize = NSSize(width: Appearance.minimumWorkspaceWidth,height: 480)
        session.dialogs.window = window
        let host = NSHostingView(rootView: WorkshopContainer(session: session))
        host.sizingOptions = []
        window.contentView = host; window.delegate = self
        if let screen = NSScreen.main {
            window.minSize.width = min(window.minSize.width,screen.visibleFrame.width-24)
            window.maxSize = screen.visibleFrame.insetBy(dx: 8,dy: 8).size
            window.setFrame(WindowPlacement.initialFrame(visibleFrame: screen.visibleFrame),display: false)
        }
        window.makeKeyAndOrderFront(nil); self.window = window
        if let screenshot = session.options.screenshot {
            session.captureInterface = { [weak window] in
                guard let view = window?.contentView,let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds,to: bitmap)
                try? bitmap.representation(using: .png,properties: [:])?.write(to: screenshot.deletingPathExtension().appendingPathExtension("ui.png"))
            }
        }
        menus = ApplicationMenu(session: session)
        NSApplication.shared.mainMenu = menus?.root
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let world = session.options.world { session.open(world) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        launchesInterface
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session.exit.closed else { session.exit.request(); return .terminateCancel }
        return .terminateNow
    }
    func windowDidResignKey(_ notification: Notification) { Task { session.releaseInput() } }
    func windowDidChangeScreen(_ notification: Notification) {
        guard let window,let screen = window.screen,!window.styleMask.contains(.fullScreen) else { return }
        window.minSize = NSSize(width: min(Appearance.minimumWorkspaceWidth,screen.visibleFrame.width-16),height: min(480,screen.visibleFrame.height-16))
        window.maxSize = screen.visibleFrame.insetBy(dx: 8,dy: 8).size
        window.setFrame(WindowPlacement.constrained(window.frame,to: screen.visibleFrame),display: true)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { session.exit.quit(save: false); return false }

}

@main enum Launcher {
    @MainActor static func main() {
        do {
            let launchesInterface = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            let options = try LaunchOptions(launchesInterface ? Array(CommandLine.arguments.dropFirst()) : [])
            WorkScheduler.shared.configure(launchesInterface ? options.diagnostics : .off,profile: DiagnosticLogging.profile)
            if let batch = options.batch {
                Task {
                    do { let report = try await NativeBatch.run(batch); FileHandle.standardOutput.write(Data((report+"\n").utf8)); exit(0) }
                    catch { FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8)); exit(1) }
                }
                dispatchMain()
            }
            if options.benchmark {
                Task {
                    do { try await TerrainBenchmark.run(options); exit(0) }
                    catch { FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8)); exit(1) }
                }
                dispatchMain()
            }
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            let delegate = ApplicationDelegate(options: options,launchesInterface: launchesInterface); app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8)); exit(1)
        }
    }
}
