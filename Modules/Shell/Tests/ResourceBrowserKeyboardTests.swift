import AppKit
import PixelUI
import SwiftUI
import XCTest

@testable import DataUI

@MainActor final class ResourceBrowserKeyboardTests: XCTestCase {
    func testMarkedNativeSearchTextKeepsReturnEscapeSpaceAndArrowsUntilCompositionFinishes() async throws {
        let browser = makeBrowser()
        browser.search = "Player"
        await browser.update()
        var chosen: [String] = []
        var closes = 0
        let host = CatalogKeyboardHost(ResourceBrowser(browser: browser, selected: "", onClose: { closes += 1 }) { chosen.append($0.identifier) })
        defer { host.close() }
        try await host.focusSearch()
        let editor = try XCTUnwrap(try host.searchField().currentEditor() as? NSTextView)
        editor.setMarkedText("ぷ", selectedRange: .init(location: 1, length: 0), replacementRange: .init(location: 6, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        let input = try host.keyInput()
        let keys: [(String, UInt16)] = [
            ("\r", 36), ("\u{3}", 76), ("\u{1b}", 53), (" ", 49),
            ("\u{f702}", 123), ("\u{f703}", 124), ("\u{f701}", 125), ("\u{f700}", 126),
        ]
        for (text, code) in keys {
            XCTAssertFalse(input.route(try host.event(text, code: code)))
            XCTAssertTrue(editor.hasMarkedText())
        }
        XCTAssertTrue(chosen.isEmpty)
        XCTAssertEqual(closes, 0)
        editor.unmarkText()
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertTrue(input.route(try host.event("\u{1b}", code: 53)))
        XCTAssertEqual(closes, 1)
        XCTAssertFalse(host.window.isVisible)
    }

    func testSearchKeepsTextArrowsAndReturnChoosesTheFocusedResource() async throws {
        let browser = makeBrowser()
        browser.search = "Player"
        await browser.update()
        var chosen: [String] = []
        var parentApplies = 0
        let view = ResourceBrowser(browser: browser, selected: "") { chosen.append($0.identifier) }
            .onKeyPress(.return) {
                parentApplies += 1
                return .handled
            }
        let host = CatalogKeyboardHost(view)
        defer { host.close() }
        try await host.focusSearch()
        let field = try host.searchField()
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        try host.key("\u{f702}", code: 123)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 5, length: 0))
        try host.key("\u{f702}", code: 123, modifiers: .shift)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 4, length: 1))
        XCTAssertTrue(chosen.isEmpty)
        try host.key("\u{f701}", code: 125)
        await host.settle()
        try host.key("\u{f703}", code: 124)
        await host.settle()
        try host.key("\r", code: 36)
        await host.settle()
        XCTAssertEqual(chosen, ["player-01"])
        XCTAssertEqual(parentApplies, 0)
        XCTAssertFalse(host.window.isVisible)
    }

    func testVerticalArrowsFollowTheDisplayedRowsAndReturnToSearch() async throws {
        let browser = makeBrowser()
        browser.search = "Player"
        await browser.update()
        var chosen: [String] = []
        let host = CatalogKeyboardHost(ResourceBrowser(browser: browser, selected: "") { chosen.append($0.identifier) })
        defer { host.close() }
        try await host.focusSearch()
        let columns = try host.firstRowCount()
        XCTAssertGreaterThan(columns, 1)
        for _ in 0..<2 {
            try host.key("\u{f701}", code: 125)
            await host.settle()
        }
        try host.key("\r", code: 36)
        await host.settle()
        XCTAssertEqual(chosen, [String(format: "player-%02d", columns)])
        for _ in 0..<2 {
            try host.key("\u{f700}", code: 126)
            await host.settle()
        }
        XCTAssertNotNil(try host.searchField().currentEditor())
        let editor = try XCTUnwrap(try host.searchField().currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 3, length: 0))
        try host.key("\u{f703}", code: 124)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 4, length: 0))
        XCTAssertEqual(chosen.count, 1)
    }

    func testSearchCaretDoesNotWaitForTheResourceRefresh() async throws {
        let browser = makeBrowser()
        browser.search = "Player"
        await browser.update()
        let host = CatalogKeyboardHost(ResourceBrowser(browser: browser, selected: "") { _ in XCTFail("Caret movement does not choose") })
        defer { host.close() }
        try await host.focusSearch()
        let editor = try XCTUnwrap(try host.searchField().currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        browser.models.toggle()
        XCTAssertFalse(browser.isCurrent)
        try host.key("\u{f702}", code: 123)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 5, length: 0))
    }

    func testAnOldFocusedCardCannotBeChosenWhileTheQueryChangesOrHasNoMatches() async throws {
        let browser = makeBrowser()
        await browser.update()
        var chosen: [String] = []
        var parentApplies = 0
        let view = ResourceBrowser(browser: browser, selected: "") { chosen.append($0.identifier) }
            .onKeyPress(.return) {
                parentApplies += 1
                return .handled
            }
        let host = CatalogKeyboardHost(view)
        defer { host.close() }
        try await host.focusSearch()
        try host.key("\u{f701}", code: 125)
        await host.settle()
        browser.search = "no matching player"
        try host.key("\r", code: 36)
        await browser.update()
        await host.settle()
        try host.key("\r", code: 36)
        XCTAssertTrue(chosen.isEmpty)
        XCTAssertEqual(parentApplies, 0)
        XCTAssertEqual(browser.content?.total, 0)
        XCTAssertFalse(host.window.isVisible)
    }

    func testEscapeClosesThePickerAndTheEmbeddedCatalogLeavesEscapeToItsParent() async throws {
        for embedded in [false, true] {
            let browser = makeBrowser()
            await browser.update()
            var closes = 0
            var returns = 0
            let view = ResourceBrowser(browser: browser, selected: "", embedded: embedded, onClose: { closes += 1 }) { _ in XCTFail("Escape must not choose") }
                .onKeyPress(.escape) {
                    returns += 1
                    return .handled
                }
            let host = CatalogKeyboardHost(view)
            defer { host.close() }
            try await host.focusSearch()
            try host.key("\u{1b}", code: 53)
            await host.settle()
            XCTAssertEqual(closes, embedded ? 0 : 1)
            XCTAssertEqual(returns, embedded ? 1 : 0)
        }
    }

    func testTheNativeMonitorConsumesReturnBeforeTheParentCommand() async throws {
        let browser = makeBrowser()
        await browser.update()
        var chosen: [String] = []
        var parentApplies = 0
        let view = ResourceBrowser(browser: browser, selected: "") { chosen.append($0.identifier) }
            .onKeyPress(.return) {
                parentApplies += 1
                return .handled
            }
        let host = CatalogKeyboardHost(view)
        defer { host.close() }
        try await host.focusSearch()
        let event = try host.event("\r", code: 36)
        NSApplication.shared.sendEvent(event)
        await host.settle()
        XCTAssertEqual(chosen, ["player-00"])
        XCTAssertEqual(parentApplies, 0)
        XCTAssertFalse(host.window.isVisible)
    }

    func testTheNativeInputIsBoundToItsWindowAndFieldAndStopsWhenDetached() async throws {
        let browser = makeBrowser()
        await browser.update()
        var closes = 0
        let host = CatalogKeyboardHost(ResourceBrowser(browser: browser, selected: "", onClose: { closes += 1 }) { _ in XCTFail("No choice requested") })
        defer { host.close() }
        try await host.focusSearch()
        let keys = try host.keyInput()
        XCTAssertNotNil(keys.monitor)
        let other = CatalogKeyboardWindow(contentRect: host.root.frame, styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        defer { other.close() }
        let foreign = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: other.windowNumber, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        XCTAssertTrue(foreign.window === other)
        XCTAssertFalse(keys.route(foreign))
        let outside = NSTextField(frame: CGRect(x: 500, y: 0, width: 100, height: 28))
        host.root.addSubview(outside)
        XCTAssertTrue(host.window.makeFirstResponder(outside))
        outside.selectText(nil)
        let escape = try host.event("\u{1b}", code: 53)
        XCTAssertFalse(keys.route(escape))
        XCTAssertEqual(closes, 0)
        host.window.contentView = nil
        XCTAssertNil(keys.monitor)
        XCTAssertFalse(keys.route(escape))
    }

    private func makeBrowser() -> ResourceBrowserSession {
        let browser = ResourceBrowserSession(materials: nil, kind: "player", waitForSearch: {})
        browser.profiles = (0..<30).map { CatalogProfile(id: String(format: "player-%02d", $0), name: String(format: "Player %02d", $0)) }
        return browser
    }
}

@MainActor private final class CatalogKeyboardHost {
    let window: CatalogKeyboardWindow
    let root: NSHostingView<AnyView>

    init(_ view: some View) {
        root = NSHostingView(rootView: AnyView(view))
        root.frame = CGRect(x: 0, y: 0, width: 416, height: 420)
        window = CatalogKeyboardWindow(contentRect: root.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
    }

    func searchField() throws -> NSTextField {
        try XCTUnwrap(descendants(root).compactMap { $0 as? NSTextField }.first { $0.isEditable })
    }

    func focusSearch() async throws {
        await settle()
        let field = try searchField()
        XCTAssertTrue(window.makeFirstResponder(field))
        field.selectText(nil)
        await settle()
        XCTAssertNotNil(field.currentEditor())
    }

    func key(_ text: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
        let keys = try keyInput()
        for type: NSEvent.EventType in [.keyDown, .keyUp] {
            let event = try self.event(text, code: code, modifiers: modifiers, type: type)
            if !keys.route(event) { window.sendEvent(event) }
        }
    }

    func event(_ text: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        XCTAssertTrue(event.window === window)
        return event
    }

    func keyInput() throws -> ResourceBrowserKeyView { try XCTUnwrap(descendants(root).compactMap { $0 as? ResourceBrowserKeyView }.first) }

    func firstRowCount() throws -> Int {
        let targets = descendants(root).compactMap { $0 as? HoverHintTarget }.filter { $0.accessibilityHelp()?.hasPrefix("Player ") == true }
        let first = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.contains("\nplayer-00") == true })
        let y = first.convert(first.bounds, to: root).minY
        return targets.filter { abs($0.convert($0.bounds, to: root).minY - y) < 1 }.count
    }

    func settle() async {
        for _ in 0..<3 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(30))
        root.layoutSubtreeIfNeeded()
    }

    func close() {
        XCTAssertFalse(window.isVisible)
        root.rootView = AnyView(EmptyView())
        window.contentView = nil
        window.close()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}

@MainActor private final class CatalogKeyboardWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if place == .out { super.order(place, relativeTo: otherWin) }
    }
}
