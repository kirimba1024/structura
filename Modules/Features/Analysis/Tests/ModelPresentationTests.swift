import Analysis
import Assets
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class ModelPresentationTests: XCTestCase {
    func testIndependentReadyModelsKeepTheirOwnCameraAndLifetimeWithoutADocument() throws {
        let model = try makeModel()
        let first = ModelPresentation()
        first.publish(model)
        first.orbit.drag(dx: 70, dy: 12)
        first.orbit.zoom(8)
        first.rotationPaused = true
        let camera = first.orbit
        let revision = first.modelRevision
        let second = ModelPresentation()
        second.publish(model)
        second.orbit.drag(dx: -90, dy: -5)
        second.mode = .sides
        second.clear()
        XCTAssertNotNil(first.model)
        XCTAssertEqual(first.modelRevision, revision)
        XCTAssertEqual(first.orbit, camera)
        XCTAssertTrue(first.rotationPaused)
        first.mode = .sides
        first.mode = .model
        XCTAssertNotNil(first.model)
        XCTAssertEqual(first.modelRevision, revision)
        XCTAssertEqual(first.orbit, camera)
    }

    func testPublicationRetiresOldFailuresAndKeepsTheCamera() throws {
        let presentation = ModelPresentation()
        let model = try makeModel()
        presentation.publish(model)
        presentation.orbit.zoom(12)
        let camera = presentation.orbit
        let revision = presentation.modelRevision
        XCTAssertTrue(presentation.modelFailed(WorldError.invalid("Retired frame"), revision: revision))
        XCTAssertNotNil(presentation.failure)
        presentation.publish(model)
        XCTAssertNil(presentation.failure)
        XCTAssertGreaterThan(presentation.modelRevision, revision)
        XCTAssertFalse(presentation.modelFailed(WorldError.invalid("Late failure"), revision: revision))
        XCTAssertNil(presentation.failure)
        XCTAssertEqual(presentation.orbit, camera)
        let ready = presentation.modelRevision
        presentation.clear()
        XCTAssertNil(presentation.model)
        XCTAssertGreaterThan(presentation.modelRevision, ready)
        XCTAssertFalse(presentation.modelFailed(WorldError.invalid("Cleared frame"), revision: ready))
        XCTAssertEqual(presentation.orbit, camera)
    }

    func testFailureWhilePreparingRetriesTheSameModelWithANewRenderRevision() throws {
        let presentation = ModelPresentation()
        presentation.publish(try makeModel())
        let revision = presentation.modelRevision
        presentation.running = true
        XCTAssertFalse(presentation.modelFailed(WorldError.invalid("Old frame while preparing"), revision: revision))
        XCTAssertNil(presentation.failure)
        presentation.running = false
        presentation.retryModel()
        XCTAssertGreaterThan(presentation.modelRevision, revision)
        XCTAssertNotNil(presentation.model)
        XCTAssertNil(presentation.failure)
    }

    private func makeModel() throws -> SelectionModel {
        let value = BlockClipboard(
            dataVersion: 3955, size: .init(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        return try SelectionModel.build(value, materials: TestResources.materials())
    }
}
