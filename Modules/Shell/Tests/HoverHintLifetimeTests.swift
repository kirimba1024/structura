import PixelUI
import SwiftUI
import XCTest

@MainActor final class HoverHintLifetimeTests: XCTestCase {
    func testAdjacentControlsKeepSeparateNativeHelpAndDoNotInterceptInput() async throws {
        let host = NSHostingView(
            rootView: HStack(spacing: 4) {
                IconActionButton("magnifyingglass", title: "Search", detail: "Find objects.") {}
                IconActionButton("tshirt", title: "Equipment", detail: "Open equipment.") {}
            }.padding(8).frame(width: 120, height: 80).hoverHints())
        host.frame.size = CGSize(width: 120, height: 80)
        await waitForLayout(host)
        let search = try XCTUnwrap(targets(host).first { $0.toolTip == "Search\nFind objects." })
        let shirt = try XCTUnwrap(targets(host).first { $0.toolTip == "Equipment\nOpen equipment." })
        XCTAssertEqual(search.accessibilityHelp(), search.toolTip)
        XCTAssertEqual(shirt.accessibilityHelp(), shirt.toolTip)
        XCTAssertFalse(search.convert(search.bounds, to: host).intersects(shirt.convert(shirt.bounds, to: host)))
        XCTAssertNil(search.hitTest(NSPoint(x: search.bounds.midX, y: search.bounds.midY)))
        XCTAssertNil(shirt.hitTest(NSPoint(x: shirt.bounds.midX, y: shirt.bounds.midY)))
    }

    func testMovingAControlKeepsItsNativeHelpAttachedToItsCurrentRectangle() async throws {
        let host = NSHostingView(
            rootView: IconActionButton("magnifyingglass", title: "Search", detail: "Find objects.") {}
                .frame(width: 28, height: 28).padding(40).hoverHints())
        host.frame.size = CGSize(width: 108, height: 108)
        await waitForLayout(host)
        let target = try XCTUnwrap(targets(host).first { $0.toolTip == "Search\nFind objects." })
        let original = target.convert(target.bounds, to: host)
        XCTAssertEqual(target.visibleRect.size, CGSize(width: 28, height: 28))
        target.frame.origin.x += 8
        XCTAssertNotEqual(target.convert(target.bounds, to: host), original)
        XCTAssertEqual(target.toolTip, "Search\nFind objects.")
    }

    func testReusingAControlReplacesItsNativeTooltipAndAccessibilityHelp() async throws {
        func content(_ shirt: Bool) -> some View {
            IconActionButton(shirt ? "tshirt" : "magnifyingglass", title: shirt ? "Equipment" : "Search", detail: "Open panel.") {}
                .frame(width: 28, height: 28).padding(40).hoverHints()
        }
        let host = NSHostingView(rootView: content(false))
        host.frame.size = CGSize(width: 108, height: 108)
        await waitForLayout(host)
        let search = try XCTUnwrap(targets(host).first { $0.toolTip == "Search\nOpen panel." })
        host.rootView = content(true)
        await waitForLayout(host)
        let shirt = try XCTUnwrap(targets(host).first { $0.toolTip == "Equipment\nOpen panel." })
        XCTAssertNotEqual(search.toolTip, "Search\nOpen panel.")
        XCTAssertEqual(shirt.accessibilityHelp(), "Equipment\nOpen panel.")
    }

    func testDisablingAndRemovingAControlClearsNativeTooltipRegistration() async throws {
        func content(_ shown: Bool, enabled: Bool) -> some View {
            Group {
                if shown { Color.clear.frame(width: 28, height: 28).hoverHint("Details\nOpen details.").hoverHintsEnabled(enabled) }
            }.frame(width: 80, height: 80).hoverHints()
        }
        let host = NSHostingView(rootView: content(true, enabled: true))
        host.frame.size = CGSize(width: 80, height: 80)
        await waitForLayout(host)
        let original = try XCTUnwrap(targets(host).first { $0.toolTip == "Details\nOpen details." })
        host.rootView = content(true, enabled: false)
        await waitForLayout(host)
        let disabled = try XCTUnwrap(targets(host).first { $0.accessibilityHelp() == "Details\nOpen details." })
        XCTAssertFalse(disabled.enabled)
        XCTAssertNil(disabled.toolTip)
        host.rootView = content(false, enabled: true)
        await waitForLayout(host)
        XCTAssertFalse(original.enabled)
        XCTAssertNil(original.toolTip)
        XCTAssertNil(original.accessibilityHelp())
        XCTAssertTrue(targets(host).isEmpty)
    }

    func testNativeTooltipKeepsShortAndLongTextWithoutResizingItsControl() async throws {
        let long = String(repeating: "Opens the creature page with its saved data. ", count: 4)
        for text in ["Baby", long] {
            let host = NSHostingView(rootView: Color.clear.frame(width: 40, height: 20).hoverHint(text).frame(width: 640, height: 240))
            host.frame.size = CGSize(width: 640, height: 240)
            await waitForLayout(host)
            let target = try XCTUnwrap(targets(host).first { $0.toolTip == text })
            XCTAssertEqual(target.accessibilityHelp(), text)
            XCTAssertEqual(target.bounds.size, CGSize(width: 40, height: 20))
        }
    }

    func testScrollingClipsTheNativeTooltipRegionWithItsControl() async throws {
        let host = NSHostingView(
            rootView: VStack(spacing: 0) {
                Color.clear.frame(width: 80, height: 28).hoverHint("First row")
                Color.clear.frame(width: 80, height: 272)
            }.frame(width: 80, height: 300))
        let clip = NSClipView(frame: NSRect(x: 0, y: 0, width: 80, height: 80))
        host.frame.size = CGSize(width: 80, height: 300)
        clip.documentView = host
        await waitForLayout(clip)
        let target = try XCTUnwrap(targets(host).first { $0.toolTip == "First row" })
        XCTAssertEqual(target.visibleRect.height, 28)
        clip.scroll(to: NSPoint(x: 0, y: 100))
        await waitForLayout(clip)
        XCTAssertTrue(target.visibleRect.isEmpty)
        XCTAssertEqual(target.toolTip, "First row")
        clip.scroll(to: .zero)
        await waitForLayout(clip)
        XCTAssertEqual(target.visibleRect.height, 28)
    }

    func testIndependentHintScopesKeepTheirOwnEnabledState() async throws {
        func content(_ enabled: Bool) -> some View {
            Color.clear.frame(width: 28, height: 28).hoverHint("Details").hoverHintsEnabled(enabled).hoverHints()
        }
        let first = NSHostingView(rootView: content(true))
        let second = NSHostingView(rootView: content(true))
        first.frame.size = CGSize(width: 28, height: 28)
        second.frame.size = CGSize(width: 28, height: 28)
        await waitForLayout(first)
        await waitForLayout(second)
        first.rootView = content(false)
        await waitForLayout(first)
        XCTAssertNil(try XCTUnwrap(targets(first).first).toolTip)
        XCTAssertEqual(try XCTUnwrap(targets(second).first).toolTip, "Details")
    }

    func testUnrelatedRedrawsDoNotRegisterTheSameTooltipAgain() async throws {
        func content(_ counter: Int, text: String) -> some View {
            Color.clear.frame(width: 28, height: 28).hoverHint(text).overlay { Text(String(counter)) }.frame(width: 80, height: 80)
        }
        let host = NSHostingView(rootView: content(0, text: "Erase\nRemove blocks under the pointer."))
        host.frame.size = CGSize(width: 80, height: 80)
        await waitForLayout(host)
        let target = try XCTUnwrap(targets(host).first)
        let changes = HintChanges()
        let observation = target.observe(\.toolTip, options: [.new]) { _, change in
            MainActor.assumeIsolated { changes.values.append(change.newValue ?? nil) }
        }
        defer { observation.invalidate() }
        for counter in 1...8 {
            host.rootView = content(counter, text: "Erase\nRemove blocks under the pointer.")
            await waitForLayout(host)
            XCTAssertTrue(targets(host).contains { $0 === target })
        }
        XCTAssertTrue(changes.values.isEmpty)
        host.rootView = content(9, text: "Paint\nPlace the selected block.")
        await waitForLayout(host)
        XCTAssertTrue(targets(host).contains { $0 === target })
        XCTAssertEqual(changes.values, ["Paint\nPlace the selected block."])
        XCTAssertEqual(target.accessibilityHelp(), target.toolTip)
    }

    func testFieldsMenusAndDisabledVolumeControlsRegisterTheirNativeHelp() async throws {
        let reason = "This structure has no blocks"
        let host = NSHostingView(
            rootView: VStack(spacing: 4) {
                PixelIntegerField("Radius", value: .constant(1), range: 0...64, detail: "Brush radius in blocks.")
                PixelPicker(title: "Axis", selection: .constant("Y"), values: ["X", "Y", "Z"], label: { $0 })
                Toggle("Envelope", isOn: .constant(false)).toggleStyle(PixelToggleStyle())
                    .hoverHint("Envelope\nShow the structure envelope.").disabled(reason: reason)
                Slider(value: .constant(0.24), in: 0...1).hoverHint("Volume fog\nOpacity of the enabled 3D volumes.").disabled(reason: reason)
            }.frame(width: 240).padding(8))
        host.frame.size = CGSize(width: 256, height: 160)
        await waitForLayout(host)
        let expected = [
            "Radius\nRange: 0…64.\nBrush radius in blocks.", "Axis · Y",
            "Envelope\nShow the structure envelope.\nUnavailable: " + reason,
            "Volume fog\nOpacity of the enabled 3D volumes.\nUnavailable: " + reason,
        ]
        for text in expected {
            let target = try XCTUnwrap(targets(host).first { $0.toolTip == text }, text)
            XCTAssertEqual(target.accessibilityHelp(), text)
            XCTAssertGreaterThan(target.visibleRect.width, 20)
            XCTAssertGreaterThan(target.visibleRect.height, 0)
            XCTAssertNil(target.hitTest(.zero))
        }
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }
}

@MainActor private final class HintChanges {
    var values: [String?] = []
}
