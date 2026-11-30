import AppKit
import XCTest

@testable import Shell

@MainActor final class SheetDismissalTests: XCTestCase {
    func testAnAlreadyDismissedSheetNeedsNoWait() async throws {
        let window = makeWindow()
        defer { window.close() }
        let dismissed = try await WindowDialogs.waitForDismissedSheets(in: [window])
        XCTAssertTrue(dismissed)
    }

    func testEveryParentMustFinishItsSheetAndRepeatedNotificationsAreHarmless() async throws {
        let first = makeWindow()
        let second = makeWindow()
        let sheet = makeWindow()
        defer {
            first.close()
            second.close()
            sheet.close()
        }
        first.heldSheet = sheet
        second.heldSheet = sheet
        let started = expectation(description: "First parent checked")
        first.didRead = { started.fulfill() }
        var finished = false
        let waiting = Task {
            let result = try await WindowDialogs.waitForDismissedSheets(in: [first, second])
            finished = true
            return result
        }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertFalse(finished)
        let next = expectation(description: "Second parent checked")
        second.didRead = { next.fulfill() }
        first.heldSheet = nil
        NotificationCenter.default.post(name: NSWindow.didEndSheetNotification, object: first)
        await fulfillment(of: [next], timeout: 2)
        XCTAssertFalse(finished)
        second.heldSheet = nil
        NotificationCenter.default.post(name: NSWindow.didEndSheetNotification, object: second)
        let result = try await waiting.value
        XCTAssertTrue(result)
        NotificationCenter.default.post(name: NSWindow.didEndSheetNotification, object: second)
    }

    func testCancellationAndDeadlineReleaseTheWaitWithoutAcceptingALateReply() async throws {
        for cancel in [false, true] {
            let window = makeWindow()
            let sheet = makeWindow()
            defer {
                window.close()
                sheet.close()
            }
            window.heldSheet = sheet
            let started = expectation(description: "Attached sheet checked")
            window.didRead = { started.fulfill() }
            let waiting = Task { try await WindowDialogs.waitForDismissedSheets(in: [window], timeout: cancel ? .seconds(3) : .zero) }
            await fulfillment(of: [started], timeout: 2)
            if cancel {
                waiting.cancel()
                do {
                    _ = try await waiting.value
                    XCTFail("Accepted a cancelled sheet wait")
                } catch { XCTAssertTrue(error is CancellationError) }
            } else {
                let dismissed = try await waiting.value
                XCTAssertFalse(dismissed)
            }
            window.heldSheet = nil
            NotificationCenter.default.post(name: NSWindow.didEndSheetNotification, object: window)
        }
    }

    func testFileSearchHandsOffToWorldLocateAfterTheSheetDetaches() async throws {
        try await fileSearchHandoff(reopen: false)
    }

    func testReopenedFileSearchRejectsThePreviousPendingOpen() async throws {
        try await fileSearchHandoff(reopen: true)
    }

    private func fileSearchHandoff(reopen: Bool) async throws {
        let window = makeWindow()
        let sheet = makeWindow()
        defer {
            window.close()
            sheet.close()
        }
        var presentationCount = 0
        let presented = XCTestExpectation(description: "Locate world uses the window after Find is dismissed")
        let dialogs = WindowDialogs(parentPresenter: { parent, dialog, complete in
            presentationCount += 1
            XCTAssertTrue(parent === window)
            XCTAssertNil(window.attachedSheet)
            XCTAssertEqual(dialog.title, "Locate world")
            presented.fulfill()
            complete(.cancel)
        })
        dialogs.window = window
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), dialogs: dialogs)
        defer { session.stop() }
        session.sheet = .findFiles
        window.heldSheet = sheet
        let started = expectation(description: "Find waits for the attached sheet")
        window.didRead = { started.fulfill() }
        let result = RecentDocument(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), kind: .world)
        let open = try XCTUnwrap(session.openDiscoveredFile(result))
        await fulfillment(of: [started], timeout: 2)
        XCTAssertNil(session.sheet)
        XCTAssertEqual(presentationCount, 0)
        if reopen { session.sheet = .findFiles }
        window.heldSheet = nil
        NotificationCenter.default.post(name: NSWindow.didEndSheetNotification, object: window)
        await open.value
        if reopen {
            XCTAssertEqual(session.sheet, .findFiles)
            XCTAssertEqual(presentationCount, 0)
        } else {
            await fulfillment(of: [presented], timeout: 2)
            XCTAssertEqual(presentationCount, 1)
            XCTAssertNil(session.openedWorld)
        }
        await session.shutdown()
    }

    private func makeWindow() -> SheetWaitWindow {
        let window = SheetWaitWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 32, height: 32), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }
}

@MainActor private final class SheetWaitWindow: NSWindow {
    var heldSheet: NSWindow?
    var didRead: (() -> Void)?

    override var attachedSheet: NSWindow? {
        let observed = didRead
        didRead = nil
        observed?()
        return heldSheet
    }
}
