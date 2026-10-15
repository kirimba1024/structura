import XCTest

@MainActor final class LatestProfileContractTests: XCTestCase {
    func testLateSuccessCannotReplaceTheNewSelectionOrItsUnsavedInput() async throws {
        let driver = try ProfileContractDriver(delayingB: false)
        defer { driver.remove() }
        try await driver.open()
        let old = driver.selectA()
        try await driver.waitForA()
        let newest = driver.selectB()
        let accepted = await newest.value
        XCTAssertTrue(accepted)
        XCTAssertEqual(driver.state.player, "Player B")
        driver.enter(driver.state.text.replacingOccurrences(of: "42L", with: "43L"))
        let expected = driver.state
        XCTAssertTrue(expected.dirty)
        await driver.finishA()
        let installed = await old.value
        XCTAssertFalse(installed)
        XCTAssertEqual(driver.state, expected)
    }

    func testLateFailureCannotPublishAnIssueOrFinishTheNewPendingSelection() async throws {
        let driver = try ProfileContractDriver(delayingB: true)
        defer { driver.remove() }
        try await driver.open()
        let old = driver.selectA()
        try await driver.waitForA()
        let newest = driver.selectB()
        try await driver.waitForB()
        let expected = driver.state
        XCTAssertTrue(expected.loading)
        await driver.finishA(failing: true)
        let installed = await old.value
        XCTAssertFalse(installed)
        XCTAssertEqual(driver.state, expected)
        await driver.finishB()
        let accepted = await newest.value
        XCTAssertTrue(accepted)
        XCTAssertEqual(driver.state.player, "Player B")
        XCTAssertFalse(driver.state.loading)
        XCTAssertTrue(driver.state.issues.isEmpty)
    }
}
