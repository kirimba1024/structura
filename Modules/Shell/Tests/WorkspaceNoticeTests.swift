import AppKit
import Editing
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorkspaceNoticeTests: XCTestCase {
    func testSceneKeepsIssuesAccessibleWithoutRepeatingErrorsOrMovingActions() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let messages = [
            "Chunk is not fully generated", String(repeating: "Unreadable world data. ", count: 40).trimmingCharacters(in: .whitespacesAndNewlines),
        ]
        for width in [CGFloat(680), CGFloat(1040)] {
            editing.statusModel.message = ""
            let host = NSHostingView(
                rootView: WorkspaceToolbar(session: session, editing: editing)
                    .font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle())
                    .frame(width: width, alignment: .topLeading))
            host.appearance = NSAppearance(named: .aqua)
            host.frame = CGRect(x: 0, y: 0, width: width, height: 160)
            await waitForIssueHint(in: host, log: session.issues)
            let before = try frames(in: host)
            let height = host.fittingSize.height
            for (index, message) in messages.enumerated() {
                editing.fail(WorldError.invalid(message))
                await waitForIssueHint(in: host, log: session.issues)
                let targets = hints(in: host)
                XCTAssertFalse(targets.contains { $0.accessibilityHelp() == message })
                XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.hasPrefix("Issues ·") == true })
                XCTAssertTrue(session.issues.issues.contains { $0.text == message })
                XCTAssertEqual(try frames(in: host), before)
                XCTAssertEqual(host.fittingSize.height, height, accuracy: 0.5)
                try save(host, name: "scene-issues-without-banner-\(Int(width))-\(index)")
            }
        }
        await session.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func hints(in view: NSView) -> [HoverHintTarget] { descendants(view).compactMap { $0 as? HoverHintTarget } }

    private func waitForIssueHint(in host: NSView, log: IssueLog) async {
        let prefix = "Issues · \(log.countDescription)\n"
        await waitForLayout(
            host,
            when: {
                self.hints(in: host).contains { $0.accessibilityHelp()?.hasPrefix(prefix) == true }
            })
    }

    private func frames(in host: NSView) throws -> [String: CGRect] {
        let targets = hints(in: host)
        return try Dictionary(
            uniqueKeysWithValues: ["Undo", "Redo", "Save"].map { title in
                let control = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix(title + " ") == true }, title)
                return (title, control.convert(control.bounds, to: host))
            })
    }

    private func save(_ host: NSView, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let file = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file)
    }
}
