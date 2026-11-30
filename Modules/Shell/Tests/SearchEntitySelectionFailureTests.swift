import Diagnostics
import Document
import Editing
import Formats
import Foundation
import Inspection
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SearchEntitySelectionFailureTests: XCTestCase {
    func testSearchPropertiesCannotReuseAnAlreadySelectedEntityAfterItsSourceDisappearsOrBreaks() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try fixture.prepareForOpening()
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", fixture.world.appendingPathComponent("logs").path]))
        let materials = try await Task.detached { try TestResources.materials() }.value
        session.open(fixture.world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let search = editing.search
        search.kind = .creatures
        search.text = "minecraft:pig"
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        let match = try XCTUnwrap(search.result?.matches.first)
        let entity = try XCTUnwrap(match.entity)
        let point = try EntityTree.block(entity.data)
        let byCell = ObjectMatch(id: 999, isCreature: true, identity: entity.id, block: point, position: entity.position)
        let file = fixture.world.appendingPathComponent("entities/r.0.0.mca")
        let bytes = try Data(contentsOf: file)
        let revision = await editing.document.revision
        let history = await editing.document.history()
        let backing = await editing.document.persistence
        let persistence = try XCTUnwrap(backing)
        for target in [match, byCell] {
            for missing in [true, false] {
                try bytes.write(to: file)
                await editing.document.sourcesChanged(persistence, [point.column])
                await session.openSearchResultProperties(target, editing: editing)
                await editing.waitForDataChange()
                XCTAssertEqual(session.dataEditor?.target, .entities)
                XCTAssertTrue(editing.isSelected(entity))
                session.closeDataEditor()
                XCTAssertTrue(editing.isSelected(entity))
                var reason = "The entity is no longer here"
                if missing {
                    try FileManager.default.removeItem(at: file)
                    await editing.document.sourcesChanged(persistence, [point.column])
                } else {
                    try Data([1, 2, 3]).write(to: file)
                    await editing.document.sourcesChanged(persistence, [point.column])
                    do {
                        _ = try await editing.document.column(point.column)
                        XCTFail("The truncated entity region must fail to read")
                    } catch { reason = error.localizedDescription }
                }
                await session.openSearchResultProperties(target, editing: editing)
                XCTAssertNil(session.dataEditor)
                XCTAssertTrue(editing.isSelected(entity))
                XCTAssertTrue(editing.statusModel.message.contains(reason), editing.statusModel.message)
                session.closeDataEditor()
            }
        }
        try bytes.write(to: file)
        await editing.document.sourcesChanged(persistence, [point.column])
        let currentRevision = await editing.document.revision
        let currentHistory = await editing.document.history()
        XCTAssertEqual(currentRevision, revision)
        XCTAssertEqual(currentHistory.entries, history.entries)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await session.shutdown()
    }

    func testFailedPickDoesNotAcknowledgeAnEntityThatWasAlreadySelected() async throws {
        let entity = try entity()
        let errors: [(any Error)?] = [nil, WorldError.invalid("Broken entity source"), CancellationError()]
        for error in errors {
            for byCell in [true, false] {
                let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/failed-entity-pick")) { _ in
                    if let error { throw error }
                    return nil
                }
                let editing = EditingSession(document: document) { _ in }
                let issues = IssueLog(directory: nil)
                editing.issues = issues
                XCTAssertTrue(editing.select(entity))
                let message = editing.statusModel.message
                var acknowledged: WorldEntity?
                if byCell {
                    editing.selectCreature(at: try EntityTree.block(entity.data), onSelect: { acknowledged = $0 })
                } else {
                    editing.selectCreature(entity, onSelect: { acknowledged = $0 })
                }
                await editing.waitForSelection(includingEntityShape: false)
                XCTAssertNil(acknowledged)
                XCTAssertTrue(editing.isSelected(entity))
                XCTAssertEqual(editing.selectedEntity?.data, entity.data)
                if error is CancellationError {
                    XCTAssertEqual(editing.statusModel.message, message)
                    XCTAssertTrue(issues.issues.isEmpty)
                } else if error != nil {
                    XCTAssertTrue(editing.statusModel.message.contains("Broken entity source"))
                    XCTAssertEqual(issues.issues.count, 1)
                } else {
                    XCTAssertEqual(editing.statusModel.message, "The entity is no longer here")
                    XCTAssertTrue(issues.issues.isEmpty)
                }
                await editing.finish()
            }
        }
    }

    func testSuccessfulRereadAcknowledgesEvenAnUnchangedSelection() async throws {
        let entity = try entity()
        let source = source(entity)
        for byCell in [true, false] {
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/unchanged-entity-pick")) { _ in source }
            let editing = EditingSession(document: document) { _ in }
            XCTAssertTrue(editing.select(entity))
            let version = editing.selectionModel.targetVersion
            var accepted: [WorldEntity] = []
            if byCell {
                editing.selectCreature(at: try EntityTree.block(entity.data), onSelect: { accepted.append($0) })
            } else {
                editing.selectCreature(entity, onSelect: { accepted.append($0) })
            }
            await editing.waitForSelection(includingEntityShape: false)
            XCTAssertEqual(accepted, [entity])
            XCTAssertTrue(editing.isSelected(entity))
            XCTAssertEqual(editing.selectionModel.targetVersion, version)
            XCTAssertFalse(editing.statusModel.isDirty)
            await editing.finish()
        }
    }

    func testSupersededPickDoesNotAcknowledgeItsLateRead() async throws {
        let entity = try entity()
        let source = source(entity)
        let started = expectation(description: "Entity read started")
        let gate = HeldRead(started: started)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/superseded-entity-pick")) { _ in
            await gate.wait()
            return source
        }
        let editing = EditingSession(document: document) { _ in }
        var acknowledged: WorldEntity?
        editing.selectCreature(entity, onSelect: { acknowledged = $0 })
        let pending = editing.selectionModel.picking.task
        await fulfillment(of: [started], timeout: 5)
        let point = BlockPosition(x: 7, y: 2, z: 7)
        editing.choose(point, extending: false)
        await gate.release()
        await pending?.value
        await editing.waitForSelection()
        XCTAssertNil(acknowledged)
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(editing.selection, BlockSelection(point, point))
        await editing.finish()
    }

    private func entity() throws -> WorldEntity {
        try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]), "Foreign": .long(9_007_199_254_740_993),
                            "Pos": .list(type: 6, [.double(3.5), .double(2), .double(3.5)]),
                        ])
                    ])
            ).first)
    }

    private func source(_ entity: WorldEntity) -> DocumentSource {
        .init(
            column: ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity]),
            digest: Data())
    }

    private actor HeldRead {
        let started: XCTestExpectation
        var entered = false
        var continuation: CheckedContinuation<Void, Never>?

        init(started: XCTestExpectation) { self.started = started }

        func wait() async {
            guard !entered else { return }
            entered = true
            await withCheckedContinuation {
                continuation = $0
                started.fulfill()
            }
        }

        func release() {
            continuation?.resume()
            continuation = nil
        }
    }
}
