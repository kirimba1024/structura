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
