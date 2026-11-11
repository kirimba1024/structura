import MapsCore
import Meshing
import Streaming
import WorldModel
import XCTest

@MainActor final class MapEditContractTests: XCTestCase {
    func testAcceptedEditUndoRedoAndFrameEvictionMatchFreshCompleteRasters() async throws {
        let driver = try MapEditContractDriver()
        do { try await run(driver) } catch {
            await driver.close()
            throw error
        }
        await driver.close()
    }

    private func run(_ driver: MapEditContractDriver) async throws {
        try await driver.open()
        let initial = try await driver.render(plane: 6)
        try await driver.fill()
        let edited = try await driver.render(plane: 6)
        XCTAssertNotEqual(edited.pixels, initial.pixels)
        try await driver.undo()
        let undone = try await driver.render(plane: 6)
        XCTAssertEqual(undone.pixels, initial.pixels)
        XCTAssertEqual(undone.depths, initial.depths)
        try await driver.redo()
        let redone = try await driver.render(plane: 6)
        XCTAssertEqual(redone.pixels, edited.pixels)
        XCTAssertEqual(redone.depths, edited.depths)
        let (geometry, dependencies, sourceRevision, historyRevision) = try await driver.cacheKey(redone)
        XCTAssertNotNil(driver.cache.frame(geometry, dependencies: dependencies, sourceRevision: sourceRevision, historyRevision: historyRevision))
        let planes = (0..<16).filter { $0 != 6 }.prefix(13)
        for plane in planes { _ = try await driver.render(plane: plane) }
        XCTAssertNil(driver.cache.frame(geometry, dependencies: dependencies, sourceRevision: sourceRevision, historyRevision: historyRevision))
        let rebuilt = try await driver.render(plane: 6)
        XCTAssertEqual(rebuilt.pixels, redone.pixels)
        XCTAssertEqual(rebuilt.depths, redone.depths)
        XCTAssertEqual(rebuilt.known, redone.known)
        try driver.verifyOriginalFile()
    }
}
