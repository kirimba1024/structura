import MapsCore
import Meshing
import XCTest

@testable import Shell

@MainActor final class InteractionWorkflowTests: XCTestCase {
    func testAlternatingPickingReturnsTheExactEntityAndBlockWithoutEditing() async throws {
        let scenario = try await InteractionWorkflowScenario()
        do { try await scenario.verifyPicks(scenario.pick(count: 32), count: 32) } catch {
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }

    func testDragFinalFractionalPointCancelImmediateApplyAndOneUndo() async throws {
        let scenario = try await InteractionWorkflowScenario()
        do {
            for action in InteractionWorkflowScenario.DragAction.allCases {
                let result = try await scenario.drag(action)
                try await scenario.verifyDrag(result, action: action)
                try await scenario.resetDrag(action)
            }
        } catch {
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }

    func testSixSidesHaveExactPixelsDepthsOrientationAndSurviveSwitching() async throws {
        let scenario = try await PreviewWorkflowScenario(height: 16)
        defer { scenario.finish() }
        let expected = try await scenario.build()
        scenario.verify(expected)
        for sheet in try await scenario.switchViews() {
            XCTAssertEqual(sheet.views.map(\.pixels), expected.views.map(\.pixels))
            XCTAssertEqual(sheet.views.map(\.depths), expected.views.map(\.depths))
        }
    }

    func testEntitySixSidesNormalizeRotationAndPreserveTheDocument() async throws {
        let scenario = try await EntityPreviewScenario()
        do { try await scenario.verify(scenario.build()) } catch {
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }
}
