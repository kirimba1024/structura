import AppKit
import CoreFoundation
import QuartzCore
import XCTest

extension XCTestCase {
    @MainActor func waitForLayout(
        _ view: NSView, until ready: (@MainActor (NSBitmapImageRep) -> Bool)? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        repeat {
            view.layoutSubtreeIfNeeded()
            CATransaction.flush()
            guard await nextLayoutCycle(timeout: max(0, deadline - ProcessInfo.processInfo.systemUptime)) else {
                XCTFail("The main run loop did not complete a layout cycle", file: file, line: line)
                return
            }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            CATransaction.flush()
            guard !view.bounds.isEmpty else {
                XCTFail("Unable to render the laid out view", file: file, line: line)
                return
            }
            guard let ready else { return }
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                XCTFail("Unable to render the laid out view", file: file, line: line)
                return
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            if ready(bitmap) { return }
            do { try await Task.sleep(for: .milliseconds(10)) } catch {
                XCTFail("Layout wait was cancelled", file: file, line: line)
                return
            }
        } while ProcessInfo.processInfo.systemUptime < deadline
        XCTFail("The rendered view did not reach the expected state", file: file, line: line)
    }

    @MainActor private func nextLayoutCycle(timeout: TimeInterval) async -> Bool {
        let idle = XCTestExpectation(description: "Main run loop completed the current UI updates")
        guard
            let observer = CFRunLoopObserverCreateWithHandler(
                kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, false, Int.max, { _, _ in idle.fulfill() })
        else {
            return false
        }
        defer { CFRunLoopObserverInvalidate(observer) }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        CFRunLoopWakeUp(CFRunLoopGetMain())
        return await XCTWaiter.fulfillment(of: [idle], timeout: timeout) == .completed
    }
}
