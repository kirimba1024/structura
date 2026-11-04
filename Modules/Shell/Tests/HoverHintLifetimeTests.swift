import PixelUI
import SwiftUI
import XCTest

@MainActor final class HoverHintLifetimeTests: XCTestCase {
    func testUnrelatedTrackingEventsCannotChooseTheWrongControl() async throws {
        let presenter = HoverHintPresenter()
        let host = NSHostingView(
            rootView: HStack(spacing: 4) {
                IconActionButton("magnifyingglass", title: "Search", detail: "Find objects.") {}
                IconActionButton("tshirt", title: "Equipment", detail: "Open equipment.") {}
            }.padding(8).frame(width: 120, height: 80).hoverHints(using: presenter))
        host.frame.size = CGSize(width: 120, height: 80)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        let search = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix("Search\n") == true })
        let shirt = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix("Equipment\n") == true })
        let point = shirt.convert(NSPoint(x: shirt.bounds.midX, y: shirt.bounds.midY), to: nil)
        for order in [[shirt, search], [search, shirt]] {
            for target in order { target.mouseEntered(with: try event(at: point)) }
            try await Task.sleep(for: .milliseconds(380))
            XCTAssertEqual(presenter.hint?.text, "Equipment\nOpen equipment.")
            shirt.mouseExited(with: try event(at: point))
        }
    }

    func testMovingAControlCancelsPendingAndVisibleHints() async throws {
        for visible in [false, true] {
            let presenter = HoverHintPresenter()
            let host = NSHostingView(
                rootView: IconActionButton("magnifyingglass", title: "Search", detail: "Find objects.") {}
                    .frame(width: 28, height: 28).padding(40).hoverHints(using: presenter))
            host.frame.size = CGSize(width: 108, height: 108)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
            let target = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix("Search\n") == true })
            XCTAssertTrue(target.bounds.contains(target.visibleRect))
            XCTAssertEqual(target.visibleRect.size, CGSize(width: 28, height: 28))
            target.mouseEntered(with: try event(at: target.convert(NSPoint(x: 14, y: 14), to: nil)))
            try await Task.sleep(for: .milliseconds(visible ? 380 : 80))
            XCTAssertEqual(presenter.hint != nil, visible)
            target.frame.origin.x += 60
            XCTAssertNil(presenter.hint)
            try await Task.sleep(for: .milliseconds(340))
            XCTAssertNil(presenter.hint)
        }
    }

    func testReusingAControlDoesNotKeepThePreviousActionsHint() async throws {
        let presenter = HoverHintPresenter()
        func content(_ shirt: Bool) -> some View {
            IconActionButton(shirt ? "tshirt" : "magnifyingglass", title: shirt ? "Equipment" : "Search", detail: "Open panel.") {}
                .frame(width: 28, height: 28).padding(40).hoverHints(using: presenter)
        }
        let host = NSHostingView(rootView: content(false))
        host.frame.size = CGSize(width: 108, height: 108)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        let search = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix("Search\n") == true })
        let point = search.convert(NSPoint(x: 14, y: 14), to: nil)
        search.mouseEntered(with: try event(at: point))
        try await Task.sleep(for: .milliseconds(380))
        XCTAssertTrue(presenter.hint?.text.hasPrefix("Search\n") == true)
        host.rootView = content(true)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertNil(presenter.hint)
        let shirt = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix("Equipment\n") == true })
        shirt.mouseMoved(with: try event(at: point))
        try await Task.sleep(for: .milliseconds(380))
        XCTAssertTrue(presenter.hint?.text.hasPrefix("Equipment\n") == true)
        let hostTarget = try XCTUnwrap(targets(host).first { $0.accessibilityHelp() == nil })
        XCTAssertEqual(presenter.hint?.rect, shirt.convert(shirt.visibleRect, to: hostTarget))
        shirt.mouseMoved(with: try event(at: NSPoint(x: 1, y: 1)))
        XCTAssertNil(presenter.hint)
    }

    func testHintCardTakesTheSizeOfItsTextUpToTheLimit() async throws {
        let long = String(repeating: "Opens the creature page with its saved data. ", count: 4)
        for (text, widths, heights) in [("Baby", 20.0...80.0, 20.0...50.0), (long, 240.0...300.5, 60.0...200.0)] {
            let presenter = HoverHintPresenter()
            let host = NSHostingView(
                rootView: Color.clear.frame(width: 40, height: 20).hoverHint(text).frame(width: 640, height: 240, alignment: .top)
                    .hoverHints(using: presenter))
            host.frame.size = CGSize(width: 640, height: 240)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
            let target = try XCTUnwrap(targets(host).first { $0.accessibilityHelp() == text })
            target.mouseEntered(with: try event(at: target.convert(NSPoint(x: 20, y: 10), to: nil)))
            try await Task.sleep(for: .milliseconds(380))
            XCTAssertEqual(presenter.hint?.text, text)
            host.layoutSubtreeIfNeeded()
            let card = try opaqueSize(host)
            XCTAssertTrue(widths.contains(card.width) && heights.contains(card.height), "\(text.prefix(4)) card is \(card)")
        }
    }

    private func opaqueSize(_ view: NSView) throws -> CGSize {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var low = (x: Int.max, y: Int.max)
        var high = (x: -1, y: -1)
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.99 {
                low = (min(low.x, x), min(low.y, y))
                high = (max(high.x, x), max(high.y, y))
            }
        }
        let scale = Double(bitmap.pixelsWide) / view.bounds.width
        return high.x < 0 ? .zero : CGSize(width: Double(high.x - low.x + 1) / scale, height: Double(high.y - low.y + 1) / scale)
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }

    private func event(at point: NSPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    }
}
