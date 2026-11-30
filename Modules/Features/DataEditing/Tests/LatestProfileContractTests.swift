import XCTest

@MainActor final class LatestProfileContractTests: XCTestCase {
    func testLateSuccessAndFailureKeepTheReturnedProfileAndItsUnsavedInput() async throws {
        for failing in [false, true] {
            let driver = try ProfileContractDriver(delayingB: false)
            defer { driver.remove() }
            try await driver.open()
            let old = driver.selectA()
            try await driver.waitForA()
            let selectedB = await driver.selectB().value
            XCTAssertTrue(selectedB)
            let returnedA = await driver.selectA().value
            XCTAssertTrue(returnedA)
            XCTAssertEqual(driver.state.player, "Player A")
            driver.enter(driver.state.text.replacingOccurrences(of: "42L", with: "43L"))
            let expected = driver.state
            XCTAssertFalse(expected.dirty)
            await driver.finishA(failing: failing)
            let installed = await old.value
            XCTAssertFalse(installed)
            XCTAssertEqual(driver.state, expected)
        }
    }

    func testLateSuccessAndFailureCannotFinishTheReturnedPendingProfile() async throws {
        for failing in [false, true] {
            let driver = try ProfileContractDriver(delayingB: false, delayingSecondA: true)
            defer { driver.remove() }
            try await driver.open()
            let old = driver.selectA()
            try await driver.waitForA()
            let selectedB = await driver.selectB().value
            XCTAssertTrue(selectedB)
            let newest = driver.selectA()
            try await driver.waitForSecondA()
            let expected = driver.state
            XCTAssertTrue(expected.loading)
            await driver.finishA(failing: failing)
            let installed = await old.value
            XCTAssertFalse(installed)
            XCTAssertEqual(driver.state, expected)
            await driver.finishSecondA()
            let accepted = await newest.value
            XCTAssertTrue(accepted)
            XCTAssertEqual(driver.state.player, "Player A")
            XCTAssertFalse(driver.state.loading)
            XCTAssertTrue(driver.state.issues.isEmpty)
        }
    }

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
        XCTAssertFalse(expected.dirty)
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
