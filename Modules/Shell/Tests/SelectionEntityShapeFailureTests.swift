import Document
import Editing
import Foundation
import Streaming
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SelectionEntityShapeFailureTests: XCTestCase {
    func testOutlineFailureKeepsEntityDataAndCanRecoverWithoutEditingTheDocument() async throws {
        let entity = try entity()
        let document = document()
        let editing = EditingSession(document: document) { _ in }
        let cache = EntityShapeCache()
        await cache.connect(nil) { _ in throw WorldError.invalid("Broken bed column") }
        editing.entityShapes = cache
        let log = IssueLog(directory: nil)
        editing.issues = log
        editing.select(entity)
        XCTAssertTrue(editing.selectionModel.preparingEntityShape)
        await editing.waitForSelection()
        XCTAssertFalse(editing.selectionModel.preparingEntityShape)
        XCTAssertEqual(editing.selectionModel.entityShapeFailure, "Broken bed column")
        XCTAssertNil(editing.selectionModel.selectedShape)
        XCTAssertFalse(editing.selectionModel.informationUnavailable)
        XCTAssertNotNil(editing.sceneEntityBox)
        XCTAssertEqual(editing.selectedEntity, entity)
        XCTAssertEqual(editing.entityDataRequest?.entity?.data["Foreign"], .long(9_007_199_254_740_993))
        XCTAssertEqual(editing.selectionIdentity?.title, "Villager")
        XCTAssertTrue(editing.selectionIdentity?.detail.contains("Selection outline is unavailable: Broken bed column") == true)
        XCTAssertEqual(log.issues.count, 1)
        XCTAssertEqual(
            log.issues.first?.text,
            "Unable to prepare selection outline for minecraft:villager at 3.5, 64.6875, 5.5: Broken bed column")
        let before = await document.history()
        let version = editing.selectionModel.targetVersion
        await cache.connect(try TestResources.java1211Materials()) { _ in .air }
        editing.reloadSelectionInformation()
        XCTAssertNil(editing.selectionModel.entityShapeFailure)
        await editing.waitForSelection()
        XCTAssertNotNil(editing.selectionModel.selectedShape)
        XCTAssertNil(editing.selectionModel.entityShapeFailure)
        XCTAssertFalse(editing.selectionIdentity?.detail.contains("unavailable") == true)
        XCTAssertEqual(editing.selectedEntity, entity)
        XCTAssertEqual(editing.selectionModel.targetVersion, version)
        let after = await document.history()
        XCTAssertEqual(after.entries, before.entries)
        XCTAssertFalse(editing.statusModel.isDirty)
        await editing.finish()
    }

    func testLateOutlineFailureCannotReplaceAnotherEntityOrReachIssues() async throws {
        let started = expectation(description: "Bed read started")
        let reader = HeldBed(started: started)
        let cache = EntityShapeCache()
        await cache.connect(nil) { _ in try await reader.read() }
        let model = EditingSelectionModel()
        let log = IssueLog(directory: nil)
        model.issues = log
        let document = document()
        let first = try entity()
        let second = try entity(sleeping: false)
        model.selected = .init(a: .init(x: 3, y: 64, z: 5), entity: first)
        model.updateInformation(document: document, shapes: cache)
        let old = model.information.task
        await fulfillment(of: [started], timeout: 5)
        model.selected = .init(a: .init(x: 3, y: 64, z: 5), entity: second)
        model.updateInformation(document: document, shapes: cache)
        await model.information.wait()
        await reader.release()
        await old?.value
        XCTAssertEqual(model.request?.entity, second)
        XCTAssertFalse(model.preparingEntityShape)
        XCTAssertNil(model.entityShapeFailure)
        XCTAssertNil(model.informationFailure)
        XCTAssertTrue(log.issues.isEmpty)
        model.stop()
    }

    func testCancelledShapeAndMissingResourcesFinishWithoutAnError() async throws {
        let entity = try entity()
        let document = document()
        for cancelled in [true, false] {
            let cache = EntityShapeCache()
            await cache.connect(nil) { _ in
                if cancelled { throw CancellationError() }
                return .air
            }
            let model = EditingSelectionModel()
            let log = IssueLog(directory: nil)
            model.issues = log
            model.selected = .init(a: .init(x: 3, y: 64, z: 5), entity: entity)
            model.updateInformation(document: document, shapes: cache)
            await model.information.wait()
            XCTAssertFalse(model.preparingEntityShape)
            XCTAssertNil(model.selectedShape)
            XCTAssertNil(model.entityShapeFailure)
            XCTAssertNil(model.informationFailure)
            XCTAssertEqual(model.request?.entity, entity)
            XCTAssertTrue(log.issues.isEmpty)
            model.stop()
        }
    }

    private func document() -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory/selection-entity-shape")) { _ in nil }
    }

    private func entity(sleeping: Bool = true) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:villager"), "UUID": .ints([1, 2, 3, sleeping ? 4 : 5]),
            "Pos": .list(type: 6, [.double(3.5), .double(64.6875), .double(5.5)]), "Foreign": .long(9_007_199_254_740_993),
        ]
        if sleeping {
            fields["SleepingX"] = .int(3)
            fields["SleepingY"] = .int(64)
            fields["SleepingZ"] = .int(5)
        }
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }

    private actor HeldBed {
        let started: XCTestExpectation
        var waiting: CheckedContinuation<Void, Never>?

        init(started: XCTestExpectation) { self.started = started }

        func read() async throws -> BlockState? {
            await withCheckedContinuation {
                waiting = $0
                started.fulfill()
            }
            throw WorldError.invalid("Late previous bed failure")
        }

        func release() {
            waiting?.resume()
            waiting = nil
        }
    }
}
