import XCTest
@testable import Structura

@MainActor final class MapWorkflowTests: XCTestCase {
    func testFourModesKeepExactBlocksMarkersAndPreparedGestures() async throws {
        let scenario = try await MapWorkflowScenario()
        do {
            try await scenario.verifyModes(scenario.modes())
        } catch { await scenario.finish(); throw error }
        await scenario.finish()
    }

    func testFilteredLocalEditAndUndoKeepExactHitsWithoutReadingAgain() async throws {
        let scenario = try await MapWorkflowScenario()
        do {
            try await scenario.verifyFilterAndEdit(scenario.filterAndEdit())
        } catch { await scenario.finish(); throw error }
        await scenario.finish()
    }
}
