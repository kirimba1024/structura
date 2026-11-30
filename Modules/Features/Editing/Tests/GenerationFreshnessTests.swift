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
        model.profile.depth = 40
        model.domeTerrainReach = 18
        XCTAssertTrue(model.isCurrent)
        let snapshot = try XCTUnwrap(model.snapshot)
        let restored = EditingGenerationModel()
        restored.restore(snapshot)
        XCTAssertTrue(restored.isCurrent)
        XCTAssertEqual(restored.profile.bulge, 12)
        XCTAssertEqual(restored.profile.soil, 8)
        XCTAssertEqual(restored.profile.glassGap, 4)
        XCTAssertEqual(restored.profile.depth, 40)
        XCTAssertEqual(restored.domeTerrainReach, 18)
        XCTAssertEqual(restored.requestedProfile(for: .dome).depth, 18)
        restored.selectedGenerator = .ground
        XCTAssertFalse(restored.isCurrent)
    }

    func testActiveInputsSeedAndGeneratorStillInvalidateThePreparedResult() {
        for change in 0..<5 {
            let model = ready()
            switch change {
            case 0: model.domeTerrainReach += 1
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
        model.domeTerrainReach = 0
        XCTAssertFalse(model.isCurrent)
        model.presented(.dome, profile: model.requestedProfile(for: .dome), seed: model.seed, id: UUID(), summary: "Invalid test input")
        XCTAssertFalse(model.isCurrent)
    }

    func testGroundAndDomeDepthsStayIndependentAcrossSwitchingAndPreviewHistory() throws {
        let model = EditingGenerationModel()
        model.profile.depth = 40
        model.domeTerrainReach = 8
        model.selectedGenerator = .ground
        model.presented(.ground, profile: model.requestedProfile(for: .ground), seed: model.seed, id: UUID(), summary: "Ground")
        XCTAssertTrue(model.isCurrent)
        model.domeTerrainReach = 12
        XCTAssertTrue(model.isCurrent)
        let ground = try XCTUnwrap(model.snapshot)
        model.selectedGenerator = .dome
        model.presented(.dome, profile: model.requestedProfile(for: .dome), seed: model.seed, id: UUID(), summary: "Dome")
        XCTAssertTrue(model.isCurrent)
        model.profile.depth = 60
        XCTAssertTrue(model.isCurrent)
        let dome = try XCTUnwrap(model.snapshot)
        model.restore(ground)
        XCTAssertEqual(model.requestedProfile(for: .ground).depth, 40)
        XCTAssertEqual(model.requestedProfile(for: .dome).depth, 12)
        XCTAssertTrue(model.isCurrent)
        model.restore(dome)
        XCTAssertEqual(model.requestedProfile(for: .ground).depth, 60)
        XCTAssertEqual(model.requestedProfile(for: .dome).depth, 12)
        XCTAssertTrue(model.isCurrent)
        model.domeTerrainReach = 0
        XCTAssertFalse(model.isCurrent)
        model.restore(ground)
        model.domeTerrainReach = 0
        XCTAssertTrue(model.isCurrent)
    }

    private func ready() -> EditingGenerationModel {
        let model = EditingGenerationModel()
        model.seed = 17
        model.presented(.dome, profile: model.profile, seed: model.seed, id: UUID(), summary: "Prepared dome")
        return model
    }
}
