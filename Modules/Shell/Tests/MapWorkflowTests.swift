import XCTest

@testable import Shell

@MainActor final class MapWorkflowTests: XCTestCase {
    func testFourModesKeepExactBlocksMarkersAndPreparedGestures() async throws {
        let scenario = try await MapWorkflowScenario()
        do {
            let frames = try await scenario.modes()
            try await scenario.verifyModes(frames)
        } catch {
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }

    func testFilteredLocalEditAndUndoKeepExactHitsWithoutReadingAgain() async throws {
        let scenario = try await MapWorkflowScenario()
        do {
            let frames = try await scenario.sliceAndEdit()
            try await scenario.verifySliceAndEdit(frames)
        } catch {
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }
}
