import Analysis
import AppKit
import Document
import Meshing
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ViewParameterControlTests: XCTestCase {
    func testCutawayUsesAnExactBoundaryAndDirectSideChoiceAtBothPanelHeights() async throws {
        for height in [CGFloat(480), 900] {
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/exact-cutaway")) { _ in nil }
            let projections = ProjectionSession(document: document, settings: PreviewSettings(layers: [], coloring: .blocks), scope: .structure)
            projections.mode = .sides
            projections.showVirtual(value(SIMD3(4, 5, 3)))
            projections.section = projections.centeredSection(axis: 1)
            await projections.waitUntilIdle()
            let original = try XCTUnwrap(projections.sheet).views.map(\.pixels)
            let host = NSHostingView(rootView: IsolateProjectionPanel(projections: projections, height: height).toggleStyle(PixelToggleStyle()))
            host.frame.size = CGSize(width: Appearance.panelWidth, height: height)
            await waitForLayout(host, when: { self.fields(host).count == 1 && self.sideChoice(host) != nil })
            let field = try XCTUnwrap(fields(host).first)
            XCTAssertEqual(field.stringValue, "2")
            XCTAssertTrue(hints(host).contains { $0.hasPrefix("Cutaway boundary · Y\n") && $0.contains("Range: 1…4.") })
            XCTAssertTrue(hints(host).contains { $0.hasPrefix("Ground guide\n") && $0.contains("does not generate or change blocks") })
            let side = try XCTUnwrap(sideChoice(host))
            XCTAssertEqual(side.selectedSegment, 0)
            XCTAssertEqual(side.label(forSegment: 1), "Keep above")
            side.selectedSegment = 1
            XCTAssertTrue(side.sendAction(try XCTUnwrap(side.action), to: side.target))
            await projections.waitUntilIdle()
            await waitForLayout(host, when: { projections.section?.reversed == true })
            XCTAssertEqual(projections.section, VolumeSection(axis: 1, position: 2, reversed: true))
            XCTAssertEqual(projections.sheet?.views.map(\.pixels), original)
            for control in [field as NSView, side] {
                XCTAssertTrue(host.bounds.contains(control.convert(control.bounds, to: host)))
                XCTAssertGreaterThan(control.visibleRect.height, 12)
            }
            let history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
            projections.cancel()
        }
    }

    func testTwoLayerAxisHasOneExactInternalBoundaryAndOneLayerHasNone() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/thin-cutaway")) { _ in nil }
        let projections = ProjectionSession(document: document, settings: PreviewSettings(layers: [], coloring: .blocks), scope: .structure)
        projections.mode = .sides
        projections.showVirtual(value(SIMD3(1, 2, 1)))
        projections.section = projections.centeredSection(axis: 1)
        await projections.waitUntilIdle()
        let host = NSHostingView(rootView: IsolateProjectionPanel(projections: projections, height: 480).toggleStyle(PixelToggleStyle()))
        host.frame.size = CGSize(width: Appearance.panelWidth, height: 480)
        await waitForLayout(host, when: { self.fields(host).count == 1 })
        let field = try XCTUnwrap(fields(host).first)
        XCTAssertEqual(field.stringValue, "1")
        XCTAssertTrue(hints(host).contains { $0.hasPrefix("Cutaway boundary · Y\n") && $0.contains("Range: 1…1.") })
        projections.showVirtual(value(SIMD3(repeating: 1)))
        await projections.waitUntilIdle()
        await waitForLayout(host, when: { self.fields(host).isEmpty })
        XCTAssertNil(projections.section)
        XCTAssertNil(sideChoice(host))
        projections.cancel()
    }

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
    private func fields(_ view: NSView) -> [NSTextField] { descendants(view).compactMap { $0 as? NSTextField }.filter(\.isEditable) }
    private func hints(_ view: NSView) -> [String] { descendants(view).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() } }
    private func sideChoice(_ view: NSView) -> NSSegmentedControl? {
        descendants(view).compactMap { $0 as? NSSegmentedControl }.first { $0.segmentCount == 2 && $0.label(forSegment: 0) == "Keep below" }
    }
    private func value(_ size: SIMD3<Int>) -> BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: size, palette: [.init(name: "minecraft:stone", properties: [:])],
            indices: .init(repeating: 0, count: size.x * size.y * size.z), objects: [])
    }
}

private struct LightingParameterHost: View {
    let session: DocumentSession
    var body: some View { SceneLightingControls(session: session).controls }
}
