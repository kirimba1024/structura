import AppKit
import Document
import Editing
import Inspection
import Observation
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class NamedModeControlTests: XCTestCase {
    func testTwoModeChoiceDrawsBothNamesAndKeepsItsWidthWhenUnavailable() async throws {
        let values = ModeValues()
        let host = NSHostingView(rootView: CaptionModeHost(values: values))
        host.appearance = NSAppearance(named: .aqua)
        host.frame.size = CGSize(width: 320, height: 28)
        await waitForLayout(host)
        let before = try frame("Recent issues\n", in: host)
        XCTAssertGreaterThan(before.width, 60)
        XCTAssertLessThanOrEqual(before.width, host.bounds.width)
        XCTAssertGreaterThan(try captionPixels(in: host, frame: before), 30)
        values.recordsShown = true
        await waitForLayout(host, when: { values.recordsShown && self.hint("Unreadable records\n", in: host) != nil })
        XCTAssertEqual(try frame("Unreadable records\n", in: host), before)
        XCTAssertGreaterThan(try captionPixels(in: host, frame: before), 30)
        XCTAssertTrue(try XCTUnwrap(hint("Unreadable records\n", in: host)?.accessibilityHelp()).contains("Click for Recent issues."))
        values.enabled = false
        await waitForLayout(
            host, when: { self.hint("Unreadable records\n", in: host)?.accessibilityHelp()?.hasSuffix("Unavailable: Wait for the edit") == true })
        XCTAssertEqual(try frame("Unreadable records\n", in: host), before)
        XCTAssertGreaterThan(try captionPixels(in: host, frame: before), 30)
        values.enabled = true
        await waitForLayout(host, when: { self.hint("Unreadable records\n", in: host)?.accessibilityHelp()?.contains("Unavailable:") == false })
        values.recordsShown = false
        await waitForLayout(host, when: { !values.recordsShown })
        XCTAssertEqual(try frame("Recent issues\n", in: host), before)
    }

    func testNativeListsAndSegmentsExposeTheirPurposeAndDirectNamedChoices() async throws {
        let values = ModeValues()
        let host = NSHostingView(rootView: NativeModeHost(values: values))
        host.frame.size = CGSize(width: 320, height: 96)
        await waitForLayout(host)
        let popup = try XCTUnwrap(descendants(host).compactMap { $0 as? NSPopUpButton }.first)
        let segments = try XCTUnwrap(descendants(host).compactMap { $0 as? NSSegmentedControl }.first)
        XCTAssertEqual(popup.accessibilityLabel(), "Detail level")
        XCTAssertEqual(popup.titleOfSelectedItem, "Low")
        XCTAssertNotEqual((popup.cell as? NSPopUpButtonCell)?.arrowPosition, .noArrow)
        XCTAssertEqual(popup.itemTitles, ["Low", "Medium", "High"])
        XCTAssertEqual(segments.accessibilityLabel(), "Object kind")
        XCTAssertEqual((0..<segments.segmentCount).compactMap { segments.label(forSegment: $0) }, ["Blocks", "Creatures", "Items"])
        popup.selectItem(withTitle: "High")
        XCTAssertTrue(popup.sendAction(try XCTUnwrap(popup.action), to: popup.target))
        segments.selectedSegment = 2
        XCTAssertTrue(segments.sendAction(try XCTUnwrap(segments.action), to: segments.target))
        await waitForLayout(host, when: { values.detail == "High" && values.kind == "Items" })
        XCTAssertEqual(popup.titleOfSelectedItem, "High")
        XCTAssertTrue(segments.isSelected(forSegment: 2))
        values.enabled = false
        await waitForLayout(host, when: { !popup.isEnabled && !segments.isEnabled })
        popup.selectItem(at: 0)
        _ = popup.sendAction(popup.action, to: popup.target)
        segments.selectedSegment = 0
        _ = segments.sendAction(segments.action, to: segments.target)
        XCTAssertEqual(values.detail, "High")
        XCTAssertEqual(values.kind, "Items")
    }

    func testWorldSearchAreaNamesRemainDirectAndCanLeaveAClearedSelectionWithoutStartingSearch() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/search-area-controls")) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        editing.select(BlockSelection(.zero, .zero))
        let search = editing.search
        let generation = search.generation
        let host = NSHostingView(rootView: SearchScopeActions(search: search, editing: editing))
        host.frame.size = CGSize(width: 320, height: 28)
        await waitForLayout(host)
        let popup = try XCTUnwrap(descendants(host).compactMap { $0 as? NSPopUpButton }.first)
        XCTAssertEqual(popup.accessibilityLabel(), "Search area")
        XCTAssertEqual(popup.itemTitles, ["Nearby", "This dimension", "In selection"])
        choose("This dimension", in: popup)
        XCTAssertEqual(search.scope, .wholeWorld)
        XCTAssertFalse(search.inSelection)
        choose("In selection", in: popup)
        XCTAssertTrue(search.inSelection)
        editing.selectionModel.selected = EditingSelectionState()
        await waitForLayout(host, when: { popup.selectedItem?.isEnabled == false })
        XCTAssertEqual(popup.titleOfSelectedItem, "In selection")
        XCTAssertTrue(popup.isEnabled)
        choose("Nearby", in: popup)
        await waitForLayout(host, when: { !search.inSelection && search.scope == .nearby })
        XCTAssertEqual(search.generation, generation)
        XCTAssertNil(search.result)
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    private func choose(_ title: String, in popup: NSPopUpButton) {
        popup.selectItem(withTitle: title)
        _ = popup.sendAction(popup.action, to: popup.target)
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }

    private func hint(_ prefix: String, in host: NSView) -> HoverHintTarget? {
        descendants(host).compactMap { $0 as? HoverHintTarget }.first { $0.accessibilityHelp()?.hasPrefix(prefix) == true }
    }

    private func frame(_ prefix: String, in host: NSView) throws -> CGRect {
        let target = try XCTUnwrap(hint(prefix, in: host))
        return target.convert(target.bounds, to: host)
    }

    private func captionPixels(in host: NSView, frame: CGRect) throws -> Int {
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
        let background = try XCTUnwrap(bitmap.colorAt(x: Int((frame.maxX - 4) * scale), y: Int(frame.midY * scale))?.usingColorSpace(.sRGB))
        var count = 0
        for y in Int((frame.minY + 5) * scale)..<Int((frame.maxY - 5) * scale) {
            for x in Int((frame.minX + 28) * scale)..<Int((frame.maxX - 8) * scale) {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                if max(
                    abs(color.redComponent - background.redComponent), abs(color.greenComponent - background.greenComponent),
                    abs(color.blueComponent - background.blueComponent)) > 0.15
                {
                    count += 1
                }
            }
        }
        return count
    }
}

@MainActor @Observable private final class ModeValues {
    var recordsShown = false
    var enabled = true
    var detail = "Low"
    var kind = "Blocks"
}

private struct CaptionModeHost: View {
    @Bindable var values: ModeValues
    var body: some View {
        PixelChoiceToggle(
            selection: $values.recordsShown, values: (false, true), symbol: { $0 ? "exclamationmark.triangle" : "list.bullet" },
            title: { $0 ? "Unreadable records" : "Recent issues" }, detail: { $0 ? "Review unreadable records." : "Show recent issues." }
        ).disabled(reason: values.enabled ? nil : "Wait for the edit")
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct NativeModeHost: View {
    @Bindable var values: ModeValues
    var body: some View {
        VStack {
            PixelPicker(title: "Detail level", selection: $values.detail, values: ["Low", "Medium", "High"], label: { $0 })
            PixelSegmentedPicker(title: "Object kind", selection: $values.kind, values: ["Blocks", "Creatures", "Items"], label: { $0 })
        }.disabled(!values.enabled)
    }
}
