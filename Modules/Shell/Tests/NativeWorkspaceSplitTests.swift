import AppKit
import SwiftUI
import XCTest

@testable import Shell

@MainActor final class NativeWorkspaceSplitTests: XCTestCase {
    func testNativePaneStartsAtPreferredWidthAndRemembersItAcrossHideAndWindowResize() {
        let controller = WorkspaceSplitController()
        controller.update(content: AnyView(Color.clear), panel: AnyView(Color.clear), shown: true, preferredWidth: 320, resized: { _ in })
        let window = window(controller)
        defer {
            controller.stop()
            window.contentViewController = nil
            window.close()
        }
        settle(controller)
        XCTAssertEqual(controller.splitView.bounds.width, 1040, accuracy: 0.5)
        XCTAssertEqual(controller.panelHost.view.bounds.width, 320, accuracy: 0.5)
        let mainFrame = controller.contentHost.view.convert(controller.contentHost.view.bounds, to: controller.splitView)
        let panelFrame = controller.panelHost.view.convert(controller.panelHost.view.bounds, to: controller.splitView)
        XCTAssertEqual(mainFrame.maxX + controller.splitView.dividerThickness, panelFrame.minX, accuracy: 0.5)
        let width = controller.panelHost.view.bounds.width
        controller.update(content: AnyView(Color.clear), panel: AnyView(Color.clear), shown: false, preferredWidth: 320, resized: { _ in })
        settle(controller)
        XCTAssertTrue(controller.panelItem.isCollapsed)
        XCTAssertEqual(controller.contentHost.view.bounds.width, 1040, accuracy: 0.5)
        controller.update(content: AnyView(Color.clear), panel: AnyView(Color.clear), shown: true, preferredWidth: 320, resized: { _ in })
        settle(controller)
        XCTAssertEqual(controller.panelHost.view.bounds.width, width, accuracy: 0.5, geometry(controller))
        window.setContentSize(CGSize(width: 1440, height: 600))
        settle(controller)
        XCTAssertEqual(controller.panelHost.view.bounds.width, width, accuracy: 0.5, geometry(controller))
    }

    func testNativeDividerResizesWithinThePanelBudgetAndReportsItsActualWidth() {
        let controller = WorkspaceSplitController()
        var reported: [CGFloat] = []
        controller.update(content: AnyView(Color.clear), panel: AnyView(Color.clear), shown: true, preferredWidth: 320, resized: { reported.append($0) })
        let window = window(controller)
        defer {
            controller.stop()
            window.contentViewController = nil
            window.close()
        }
        settle(controller)
        for width in [CGFloat(240), 420, 480] {
            controller.splitView.setPosition(controller.splitView.bounds.width - width - controller.splitView.dividerThickness, ofDividerAt: 0)
            settle(controller)
            XCTAssertEqual(controller.panelHost.view.bounds.width, width, accuracy: 0.5, geometry(controller))
            XCTAssertEqual(reported.last ?? 0, width, accuracy: 0.5)
        }
    }

    private func window(_ controller: NSViewController) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(CGSize(width: 1040, height: 600))
        return window
    }

    func testHostedPanesReceiveTheOuterEnvironmentAndReleaseAfterWindowRemoval() async throws {
        let state = SplitProbeState()
        var host: NSHostingView<AnyView>? = NSHostingView(
            rootView: AnyView(
                WorkspaceSplitView(shown: true, preferredWidth: 320, resized: { _ in }) {
                    SplitEnvironmentProbe(key: "content", state: state)
                } panel: {
                    SplitEnvironmentProbe(key: "panel", state: state)
                }.environment(\.splitProbeValue, "outer")))
        host?.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        for _ in 0..<10 {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(state.received, ["content": "outer", "panel": "outer"])
        state.controller = try descendants(XCTUnwrap(host)).compactMap { ($0 as? NSSplitView)?.delegate as? WorkspaceSplitController }.first
        XCTAssertNotNil(state.controller)
        window.contentView = nil
        host = nil
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(state.controller)
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private func geometry(_ controller: WorkspaceSplitController) -> String {
        "split \(controller.splitView.bounds), root \(controller.view.bounds), window \(String(describing: controller.view.window?.contentView?.frame)); arranged \(controller.splitView.arrangedSubviews.map { String(describing: type(of: $0)) + " " + String(describing: $0.frame) + " bounds " + String(describing: $0.bounds) }); host \(controller.panelHost.view.frame), bounds \(controller.panelHost.view.bounds), parent \(String(describing: controller.panelHost.view.superview?.frame))"
    }

    private func settle(_ controller: NSViewController) {
        controller.view.window?.contentView?.superview?.layoutSubtreeIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        controller.view.layoutSubtreeIfNeeded()
    }
}

@MainActor private final class SplitProbeState {
    var received: [String: String] = [:]
    weak var controller: WorkspaceSplitController?
}

private struct SplitProbeKey: EnvironmentKey {
    static let defaultValue = "missing"
}

extension EnvironmentValues {
    fileprivate var splitProbeValue: String {
        get { self[SplitProbeKey.self] }
        set { self[SplitProbeKey.self] = newValue }
    }
}

private struct SplitEnvironmentProbe: View {
    @Environment(\.splitProbeValue) private var value
    let key: String
    let state: SplitProbeState

    var body: some View { Color.clear.onAppear { state.received[key] = value } }
}
