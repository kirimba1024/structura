import AppKit
import Document
import PixelUI
import SwiftUI
import XCTest

@testable import Shell

@MainActor final class ViewParameterControlTests: XCTestCase {
    func testLightingSlidersExposeTheirPurposeAndRoundedPercentWithoutChangingTheDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = try Data(contentsOf: fixture.file)
        let original = await editing.document.snapshot().stateDigest
        session.viewOptions.savedLighting = true
        let host = NSHostingView(rootView: LightingParameterHost(session: session))
        host.frame.size = CGSize(width: 328, height: 540)
        for (value, percent) in [(Float(0.29), 29), (0.53, 53), (0.57, 57)] {
            session.viewOptions.brightness = value
            await waitForLayout(host, when: { self.hints(host).contains { $0.hasPrefix("Brightness · \(percent)%\n") } })
            let help = hints(host)
            XCTAssertTrue(help.contains { $0.hasPrefix("Brightness · \(percent)%\n") })
            XCTAssertTrue(help.contains { $0.hasPrefix("Time of day\n") })
        }
        let unchanged = await editing.document.snapshot().stateDigest
        XCTAssertEqual(unchanged, original)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func hints(_ view: NSView) -> [String] { descendants(view).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() } }
}

private struct LightingParameterHost: View {
    let session: DocumentSession
    var body: some View { SceneLightingControls(session: session).controls }
}
