import XCTest

@testable import Concurrency

final class ResourceSearchInputTests: XCTestCase {
    func testInitialCatalogAndRepeatedPagesDoNotWaitButTypedChangesDo() {
        var input = ResourceSearchInput()
        XCTAssertFalse(input.receive(""))
        XCTAssertFalse(input.receive(""))
        XCTAssertTrue(input.receive("st"))
        XCTAssertTrue(input.receive("stone"))
        XCTAssertFalse(input.receive("stone"))
    }

    func testChosenIdentifierAndClearAreImmediateAndBecomeTheNewInputBaseline() {
        var input = ResourceSearchInput()
        XCTAssertFalse(input.receive("stone"))
        XCTAssertFalse(input.receive("minecraft:stone", typing: false))
        XCTAssertFalse(input.receive("minecraft:stone"))
        XCTAssertTrue(input.receive("dirt"))
        XCTAssertFalse(input.receive("", typing: false))
        XCTAssertFalse(input.receive(""))
        XCTAssertTrue(input.receive("sand"))
    }

    func testTabOrGroupChangeBypassesTheOldQueryDelayWhileLaterTypingStillWaits() {
        var input = ResourceSearchInput()
        _ = input.receive("stone")
        XCTAssertFalse(input.receive("sheep", typing: false))
        XCTAssertTrue(input.receive("cow"))
        XCTAssertFalse(input.receive("cow", typing: false))
        XCTAssertTrue(input.receive("pig"))
    }
}
