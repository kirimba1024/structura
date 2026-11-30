import AppKit
import Darwin
import Formats
import Jigsaw
import JigsawCore
import Meshing
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class JigsawLiveInterfaceTests: XCTestCase {
    func testNativeWindowRoutesClicksSeedFocusAndOpenSheetCancellation() async throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_JIGSAW_LIVE_UI"] == "1" else {
            throw XCTSkip("Explicit permission for a visible window, local Minecraft and the accepted EULA is required")
        }
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        defer { app.setActivationPolicy(policy) }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try Data(contentsOf: fixture.file)
        let camera = root.cameraPresentation
        let file = fixture.root.appendingPathComponent("Rooms.structurajigsaw")
        _ = try JigsawProjectFiles.save(JigsawExample.preparedProject(id: "live:rooms"), to: file, expected: nil)
        let pack = try Data(contentsOf: file)
        root.workshop.createEmpty()
        await root.workshop.waitUntilReady()
        let isolate = try XCTUnwrap(root.workshop.activeEditor)
        try await isolate.openJigsawFileNow(file)
        let scene = try XCTUnwrap(root.workshop.activeEditor)
        let workspace = root.application.jigsaw
        let runtimeFile = try TestResources.repositoryURL("build/minecraft-runtime/1.21.1/runtime.json")
        let runtime = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: runtimeFile)) as? [String: Any])
        workspace.runtimeJava = URL(fileURLWithPath: try XCTUnwrap(runtime["java"] as? String))
        workspace.runtimeServer = URL(fileURLWithPath: try XCTUnwrap(runtime["server"] as? String))
        workspace.runtimeEula = URL(fileURLWithPath: try XCTUnwrap(runtime["eula"] as? String))
        let host = NSHostingView(rootView: WorkshopContainer(session: root).hoverHints())
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 1040, height: 480)
        let window = NSWindow(
            contentRect: CGRect(x: 100, y: 100, width: 1040, height: 480), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Structura — JIG08 verification"
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(CGSize(width: 1040, height: 480))
        root.dialogs.window = window
        scene.dialogs.window = window
        defer {
            window.orderOut(nil)
            window.close()
        }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate()
        do {
            try await wait(timeout: 60) { window.isKeyWindow && host.bounds.width > 1000 }
            try await click("Top", in: host)
            XCTAssertEqual(workspace.view, .top)
            let viewport = try XCTUnwrap(descendants(host).compactMap { $0 as? MetalViewport }.first { $0.session === scene })
            let view = CameraSnapshot(
                position: scene.camera.position, forward: scene.camera.forward, aspect: Float(viewport.bounds.width / viewport.bounds.height), inputAt: nil)
            let origin = try XCTUnwrap(scene.jigsawScene).origin
            let target = try XCTUnwrap(view.project(SIMD3<Double>(3.5, 4.5, 10.5) - origin.vector))
            let point = CGPoint(x: CGFloat(target.x + 1) * viewport.bounds.width / 2, y: CGFloat(target.y + 1) * viewport.bounds.height / 2)
            try mouse(at: viewport.convert(point, to: nil), in: window)
            try await wait { workspace.selectedInstance == "hall" }
            XCTAssertTrue(window.firstResponder === viewport)
            try await click("Generator and details", in: host)
            var field: NSTextField?
            try await wait {
                field = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(self.descendants).compactMap { $0 as? NSTextField }
                    .first { $0.isEditable && $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor }
                return field != nil
            }
            let seed = try XCTUnwrap(field)
            let panelWindow = try XCTUnwrap(seed.window)
            try mouse(at: seed.convert(CGPoint(x: seed.bounds.midX, y: seed.bounds.midY), to: nil), in: panelWindow)
            try await wait { panelWindow.firstResponder is NSTextView }
            let editor = try XCTUnwrap(panelWindow.firstResponder as? NSTextView)
            editor.selectAll(nil)
            for character in "9223372036854775808" { try key(String(character), code: 18, in: panelWindow) }
            try await wait { workspace.runtimeSeed == "9223372036854775808" }
            let repeatHint = try XCTUnwrap(
                panelWindow.contentView.map(descendants)?.compactMap { $0 as? HoverHintTarget }
                    .first { $0.accessibilityHelp()?.hasPrefix("Repeat seed\n") == true })
            XCTAssertTrue(repeatHint.accessibilityHelp()?.contains("whole number") == true)
            try key("\t", code: 48, in: panelWindow)
            XCTAssertFalse(scene.isFlying)
            try mouse(at: seed.convert(CGPoint(x: seed.bounds.midX, y: seed.bounds.midY), to: nil), in: panelWindow)
            try await wait { panelWindow.firstResponder is NSTextView }
            let nextEditor = try XCTUnwrap(panelWindow.firstResponder as? NSTextView)
            nextEditor.selectAll(nil)
            for character in "123" { try key(String(character), code: 18, in: panelWindow) }
            try await wait { workspace.runtimeSeed == "123" }
            let previous = workspace.project
            let preview = FileManager.default.temporaryDirectory.appendingPathComponent("Structura/JigsawPreview")
            let baseline = Set((try? FileManager.default.contentsOfDirectory(at: preview, includingPropertiesForKeys: nil)) ?? [])
            let began = ProcessInfo.processInfo.systemUptime
            try await click("Repeat seed", in: XCTUnwrap(panelWindow.contentView))
            try await wait { workspace.busy }
            let acknowledged = ProcessInfo.processInfo.systemUptime - began
            try await wait { seed.window == nil || !panelWindow.isVisible }
            var record: URL?
            var server: Int32?
            try await wait {
                let current = Set((try? FileManager.default.contentsOfDirectory(at: preview, includingPropertiesForKeys: nil)) ?? [])
                for directory in current.subtracting(baseline) where directory.hasDirectoryPath {
                    let file = directory.appendingPathComponent("process.json")
                    if let bytes = try? Data(contentsOf: file), let value = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                        let pid = (value["pid"] as? NSNumber)?.int32Value
                    {
                        record = file
                        server = pid
                    }
                }
                return server != nil
            }
            let pid = try XCTUnwrap(server, workspace.error)
            let processFile = try XCTUnwrap(record)
            let stop = ProcessInfo.processInfo.systemUptime
            try await click("Stop", in: host)
            try await wait(timeout: 12) { !workspace.busy && !root.application.jigsawCommandBusy }
            let stopSeconds = ProcessInfo.processInfo.systemUptime - stop
            let reaped = Darwin.kill(pid, 0) == -1 && errno == ESRCH
            let removed = !FileManager.default.fileExists(atPath: processFile.deletingLastPathComponent().path)
            XCTAssertTrue(reaped)
            XCTAssertTrue(removed)
            XCTAssertTrue(workspace.error.isEmpty, workspace.error)
            XCTAssertEqual(workspace.project, previous)
            XCTAssertTrue(root.workshop.activeEditor === scene)
            XCTAssertEqual(workspace.selectedInstance, "hall")
            try await click("Generator and details", in: host)
            var settingsWindow: NSWindow?
            try await wait {
                settingsWindow = NSApp.windows.filter(\.isVisible).first {
                    $0.contentView.map(self.descendants)?.contains { ($0 as? NSTextField)?.isEditable == true } == true
                }
                return settingsWindow != nil
            }
            let settings = try XCTUnwrap(settingsWindow)
            try key("\u{1b}", code: 53, in: settings)
            try await wait { !root.jigsawSettingsShown }
            let menus = ApplicationMenu(session: root)
            let open = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu?.item(withTitle: "Open Jigsaw…"))
            _ = open.target?.perform(try XCTUnwrap(open.action), with: open)
            try await wait { window.attachedSheet is NSOpenPanel }
            let picker = try XCTUnwrap(window.attachedSheet as? NSOpenPanel)
            picker.directoryURL = fixture.root
            try key("\u{1b}", code: 53, in: picker)
            try await wait { window.attachedSheet == nil && !root.application.jigsawCommandBusy }
            XCTAssertTrue(root.workshop.activeEditor === scene)
            XCTAssertEqual(workspace.selectedInstance, "hall")
            try await click("Isolate", in: host.superview ?? host)
            try await wait { root.workshop.activeEditor === isolate }
            XCTAssertEqual(root.cameraPresentation, camera)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            XCTAssertEqual(try Data(contentsOf: file), pack)
            let output = try TestResources.repositoryURL("build/dev/evidence/jigsaw-live/interface.json")
            try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            let report: [String: Any] = [
                "scope": "Visible native NSWindow; AppKit NSEvents routed through NSApplication, not physical pointer automation or input-to-present timing.",
                "size": [1040, 480], "native_mouse_picking": true, "top_view_control": true, "seed_text_focus": true,
                "invalid_int64_hint": true, "tab_keeps_flight_disabled": true, "escape_closes_popover": true,
                "native_open_sheet_escape": true, "return_restores_document_camera": true, "sources_unchanged": true,
                "repeat_button_to_busy_ms": acknowledged * 1000, "stop_seconds": stopSeconds, "server_pid": pid,
                "server_reaped": reaped, "temporary_world_removed": removed, "stop_keeps_previous_scene": workspace.project == previous,
                "generation_closes_settings": true,
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output)
        } catch {
            root.dialogs.cancel()
            await root.shutdown()
            throw error
        }
        await root.shutdown()
    }

    private func click(_ title: String, in host: NSView) async throws {
        var target: HoverHintTarget?
        try await wait {
            host.layoutSubtreeIfNeeded()
            target = self.descendants(host).compactMap { $0 as? HoverHintTarget }
                .first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true && !$0.isHiddenOrHasHiddenAncestor }
            return target != nil
        }
        let hint = try XCTUnwrap(target)
        let window = try XCTUnwrap(hint.window)
        try mouse(at: hint.convert(CGPoint(x: hint.bounds.midX, y: hint.bounds.midY), to: nil), in: window)
        try await Task.sleep(for: .milliseconds(100))
    }

    private func mouse(at point: CGPoint, in window: NSWindow) throws {
        let time = ProcessInfo.processInfo.systemUptime
        let down = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseUp, location: point, modifierFlags: [], timestamp: time + 0.03, windowNumber: window.windowNumber, context: nil,
                eventNumber: 2, clickCount: 1, pressure: 0))
        NSApp.postEvent(up, atStart: true)
        NSApp.sendEvent(down)
        if let pending = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) { NSApp.sendEvent(pending) }
    }

    private func key(_ text: String, code: UInt16, in window: NSWindow) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            NSApp.sendEvent(event)
        }
    }

    private func wait(timeout: Double = 8, file: StaticString = #filePath, line: UInt = #line, _ ready: @MainActor () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !ready(), ProcessInfo.processInfo.systemUptime < deadline {
            for _ in 0..<64 {
                guard let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.001), inMode: .default, dequeue: true) else { break }
                NSApp.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        guard ready() else {
            let windows = NSApp.windows.map { "\($0.title): visible=\($0.isVisible), key=\($0.isKeyWindow), frame=\($0.frame)" }
            let reason = "Native Jigsaw wait at line \(line), active=\(NSApp.isActive), policy=\(NSApp.activationPolicy().rawValue), windows=\(windows)"
            XCTFail(reason, file: file, line: line)
            throw WorldModel.WorldError.invalid("Native Jigsaw interaction at line \(line) did not finish")
        }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
