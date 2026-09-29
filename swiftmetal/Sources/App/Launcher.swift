import AppKit
import SwiftUI
import CoreText

@MainActor final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let session: EditorSession
    private var window: NSWindow?
    init(options: LaunchOptions) { session = EditorSession(options: options) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        if let font = Bundle.main.url(forResource: "Monocraft",withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL,.process,nil) }
        let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1200,height: 800),styleMask: [.titled,.closable,.miniaturizable,.resizable],backing: .buffered,defer: false)
        window.title = "Structura · Swift + Metal"; window.minSize = NSSize(width: 680,height: 480)
        window.contentView = NSHostingView(rootView: WorkspaceView(session: session)); window.delegate = self
        window.center(); window.makeKeyAndOrderFront(nil); self.window = window
        if let screenshot = session.options.screenshot {
            session.captureInterface = { [weak window] in
                guard let view = window?.contentView,let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds,to: bitmap)
                try? bitmap.representation(using: .png,properties: [:])?.write(to: screenshot.deletingPathExtension().appendingPathExtension("ui.png"))
            }
        }
        makeMenu(); NSApplication.shared.activate(ignoringOtherApps: true)
        if let world = session.options.world { session.open(world) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            guard await session.confirmClose() else { sender.reply(toApplicationShouldTerminate: false); return }
            await session.shutdown(); sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    func windowDidResignKey(_ notification: Notification) { session.releaseInput() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { NSApplication.shared.terminate(nil); return false }
    @objc private func openWorld() { session.chooseWorld() }
    private func makeMenu() {
        let menu = NSMenu(), app = NSMenuItem(), file = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Structura",action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Structura",action: #selector(NSApplication.terminate(_:)),keyEquivalent: "q")
        app.submenu = appMenu; menu.addItem(app)
        let fileMenu = NSMenu(title: "File")
        let open = NSMenuItem(title: "Open…",action: #selector(openWorld),keyEquivalent: "o"); open.target = self
        fileMenu.addItem(open); file.submenu = fileMenu; menu.addItem(file)
        NSApplication.shared.mainMenu = menu
    }
}

@main enum Launcher {
    @MainActor static func main() {
        do {
            let options = try LaunchOptions(ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? Array(CommandLine.arguments.dropFirst()) : [])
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
            let delegate = ApplicationDelegate(options: options); app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8)); exit(1)
        }
    }
}
