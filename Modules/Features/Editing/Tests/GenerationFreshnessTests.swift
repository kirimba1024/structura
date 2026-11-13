import Foundation
import Voxel
import XCTest

@testable import Editing

@MainActor final class GenerationFreshnessTests: XCTestCase {
    func testDomeFreshnessIgnoresGroundSettingsAndKeepsTheirRawValuesInHistory() throws {
        let model = ready()
        model.profile.bulge = 12
        model.profile.soil = 8
        model.profile.glassGap = 4
        XCTAssertTrue(model.isCurrent)
        let snapshot = try XCTUnwrap(model.snapshot)
        let restored = EditingGenerationModel()
        restored.restore(snapshot)
        XCTAssertTrue(restored.isCurrent)
        XCTAssertEqual(restored.profile.bulge, 12)
        XCTAssertEqual(restored.profile.soil, 8)
        XCTAssertEqual(restored.profile.glassGap, 4)
        restored.selectedGenerator = .ground
        XCTAssertFalse(restored.isCurrent)
    }

    func testActiveInputsSeedAndGeneratorStillInvalidateThePreparedResult() {
        for change in 0..<5 {
            let model = ready()
            switch change {
            case 0: model.profile.depth += 1
            case 1: model.profile.clearance += 1
            case 2: model.profile.glassLayers = 2
            case 3: model.seed += 1
            default: model.selectedGenerator = .ground
            }
            XCTAssertFalse(model.isCurrent)
        }
    }

    func testInvalidProfilesDoNotBecomeCurrentWhenBothNormalizationsFail() {
        let model = ready()
        model.profile.depth = 0
        XCTAssertFalse(model.isCurrent)
        model.presented(.dome, profile: model.profile, seed: model.seed, id: UUID(), summary: "Invalid test input")
        XCTAssertFalse(model.isCurrent)
    }

    private func ready() -> EditingGenerationModel {
        let model = EditingGenerationModel()
        model.seed = 17
        model.presented(.dome, profile: model.profile, seed: model.seed, id: UUID(), summary: "Prepared dome")
        return model
    }
}
