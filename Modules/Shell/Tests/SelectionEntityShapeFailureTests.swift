import Diagnostics
import Document
import Editing
import Formats
import Foundation
import Inspection
import Streaming
import Synchronization
import TestSupport
import Voxel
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

    func testRejectedResourcesLetTheCurrentOutlineFinishAndRejectAnObsoleteOutline() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let client = fixture.root.appendingPathComponent("missing.jar")
        let first = try entity()
        let second = try entity(sleeping: false)
        for changedSelection in [false, true] {
            let started = expectation(description: "Selection outline is waiting for bed data")
            let reader = HeldBed(started: started)
            let cache = EntityShapeCache()
            await cache.connect(nil) { _ in try await reader.read() }
            editing.entityShapes = cache
            editing.select(first)
            let outline = editing.selectionModel.information.task
            await fulfillment(of: [started], timeout: 5)
            let updated = await session.changeResources(client: client, packs: [])
            XCTAssertFalse(updated)
            XCTAssertTrue(editing.selectionModel.preparingEntityShape)
            XCTAssertTrue(editing.selectionModel.information.running)
            if changedSelection { editing.select(second) }
            await reader.release()
            await outline?.value
            await editing.waitForSelection()
            XCTAssertFalse(editing.selectionModel.preparingEntityShape)
            XCTAssertEqual(editing.selectedEntity, changedSelection ? second : first)
            XCTAssertEqual(editing.selectionModel.entityShapeFailure, changedSelection ? nil : "Late previous bed failure")
            XCTAssertNotNil(editing.sceneEntityBox)
            editing.clear()
        }
        XCTAssertEqual(session.issues.issues.filter { $0.text.contains("Late previous bed failure") }.map(\.occurrences), [1])
        await session.shutdown()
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

    func testSearchAndMarkerSelectionExposeCurrentEntityDataBeforeItsOutlineFinishes() async throws {
        for entry in 0..<3 {
            let actual = try entity(identified: entry != 2)
            let expected = entry == 2 ? actual : try entity(marker: 1)
            let column = ChunkColumn(
                address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [actual])
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-data-selection-\(entry)")) { address in
                address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
            }
            let baseline = await document.history()
            let editing = EditingSession(document: document) { _ in }
            let log = IssueLog(directory: nil)
            editing.issues = log
            let started = expectation(description: "Outline started for entry \(entry)")
            let reader = HeldBed(started: started)
            let cache = EntityShapeCache()
            await cache.connect(nil) { _ in try await reader.read() }
            editing.entityShapes = cache
            if entry == 1 { editing.selectCreature(at: .init(x: 3, y: 64, z: 5)) } else { editing.selectCreature(expected) }
            await fulfillment(of: [started], timeout: 5)
            XCTAssertEqual(editing.selectedEntity, actual)
            XCTAssertEqual(editing.selectionIdentity?.title, "Villager")
            XCTAssertTrue(editing.selectionModel.preparingEntityShape)
            if let request = editing.entityDataRequest {
                do {
                    let data = try await document.readEntities(request)
                    XCTAssertEqual(data.entities.count, 1)
                    XCTAssertEqual(data.entities.first?["Foreign"], .long(9_007_199_254_740_993))
                } catch { XCTFail(error.localizedDescription) }
            } else {
                XCTFail("The selected entity's data target must be available while the outline is preparing")
            }
            await reader.release()
            await editing.waitForSelection()
            XCTAssertEqual(editing.selectedEntity, actual)
            XCTAssertEqual(editing.selectionModel.entityShapeFailure, "Late previous bed failure")
            XCTAssertFalse(editing.selectionModel.informationUnavailable)
            XCTAssertNotNil(editing.sceneEntityBox)
            XCTAssertEqual(log.issues.count, 1)
            let history = await document.history()
            XCTAssertEqual(history.entries, baseline.entries)
            XCTAssertFalse(editing.statusModel.isDirty)
            await editing.finish()
        }
    }

    func testUnreadableOrMissingEntityDataCannotSelectAnOldSearchResult() async throws {
        let expected = try entity()
        for failed in [true, false] {
            for byCell in [true, false] {
                let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/entity-data-unavailable")) { _ in
                    if failed { throw WorldError.invalid("Broken entity source") }
                    return nil
                }
                let editing = EditingSession(document: document) { _ in }
                let log = IssueLog(directory: nil)
                editing.issues = log
                if byCell { editing.selectCreature(at: .init(x: 3, y: 64, z: 5)) } else { editing.selectCreature(expected) }
                await editing.waitForSelection()
                XCTAssertNil(editing.selectedEntity)
                XCTAssertNil(editing.entityDataRequest)
                XCTAssertTrue(editing.statusModel.message.contains(failed ? "Broken entity source" : "The entity is no longer here"))
                XCTAssertEqual(log.issues.isEmpty, !failed)
                await editing.finish()
            }
        }
    }

    func testAnObsoleteEntityPickCannotChangeSelectionOrReportAReadFailure() async throws {
        let target = try entity()
        let point = try EntityTree.block(target.data)
        let column = ChunkColumn(address: point.column, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [target])
        for byCell in [true, false] {
            for fails in [true, false] {
                let started = expectation(description: "Entity read started")
                let read = ExecutionGate()
                let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/obsolete-entity-pick")) { _ in
                    started.fulfill()
                    await read.wait()
                    if fails { throw WorldError.invalid("Broken entity source") }
                    return DocumentSource(column: column, digest: Data([1]))
                }
                let editing = EditingSession(document: document) { _ in }
                let issues = IssueLog(directory: nil)
                editing.issues = issues
                let message = editing.statusModel.message
                let current = Mutex(true)
                let onSelect: @MainActor (WorldEntity) -> Void = { _ in XCTFail("An obsolete pick selected an entity") }
                if byCell {
                    editing.selectCreature(at: point, onSelect: onSelect, accepting: { current.withLock { $0 } })
                } else {
                    editing.selectCreature(target, onSelect: onSelect, accepting: { current.withLock { $0 } })
                }
                await fulfillment(of: [started], timeout: 5)
                current.withLock { $0 = false }
                await read.release()
                await editing.waitForSelection()
                XCTAssertNil(editing.selectionRequest)
                XCTAssertEqual(editing.statusModel.message, message)
                XCTAssertTrue(issues.issues.isEmpty)
                await editing.finish()
            }
        }
    }

    func testSearchAndReportPropertiesOpenBeforeOutlinePreparationFinishes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let source = fixture.value
        guard case .compound(var fields)? = source.entities?.first else { return XCTFail("Missing fixture entity") }
        fields["SleepingX"] = .int(3)
        fields["SleepingY"] = .int(1)
        fields["SleepingZ"] = .int(3)
        let value = BlockClipboard(
            dataVersion: source.dataVersion, size: source.size, palette: source.palette, indices: source.indices, objects: source.objects,
            entities: [.compound(fields)])
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing, session.details)
        let search = editing.search
        search.kind = .creatures
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        let match = try XCTUnwrap(search.result?.matches.first)
        let started = expectation(description: "Search result outline started")
        let opened = expectation(description: "Search Properties opened independently")
        let reader = HeldBed(started: started)
        let cache = EntityShapeCache()
        await cache.connect(nil) { _ in try await reader.read() }
        editing.entityShapes = cache
        let opening = Task {
            await session.openSearchResultProperties(match, editing: editing)
            opened.fulfill()
        }
        await fulfillment(of: [started, opened], timeout: 5)
        XCTAssertEqual(session.dataEditor?.target, .entities)
        XCTAssertTrue(editing.isSelected(try XCTUnwrap(match.entity)))
        await editing.waitForDataChange()
        do {
            let root = try SNBT.decode(editing.objectModel.entitiesNBT)
            XCTAssertEqual(root["Entities"]?.items.first?["CustomCow"], .long(42))
        } catch { XCTFail(error.localizedDescription) }
        await reader.release()
        await opening.value
        await editing.waitForSelection()
        XCTAssertEqual(session.dataEditor?.target, .entities)
        XCTAssertEqual(editing.selectionModel.entityShapeFailure, "Late previous bed failure")
        session.closeTools()
        let missing = try entity(sleeping: false)
        let obsolete = ObjectMatch(
            id: 999, isCreature: true, identity: missing.id, block: .init(x: 3, y: 64, z: 5), position: missing.position, entity: missing)
        await session.openSearchResultProperties(obsolete, editing: editing)
        XCTAssertNil(session.dataEditor)
        XCTAssertTrue(editing.isSelected(try XCTUnwrap(match.entity)))
        XCTAssertEqual(editing.statusModel.message, "The entity is no longer here")
        editing.clear()
        session.openTools(.diagnostics)
        let report = session.crashReport
        report.text = "-- Entity --\nEntity type: minecraft:cow\nEntity's block location: (2,1,2)\n"
        report.useCurrentDimension = true
        report.parse(in: session)
        await report.wait()
        let hint = try XCTUnwrap(report.hints.first)
        let reportStarted = expectation(description: "Reported entity outline started")
        let reportOpened = expectation(description: "Report Properties opened independently")
        let reportReader = HeldBed(started: reportStarted)
        await cache.connect(nil) { _ in try await reportReader.read() }
        report.inspect(hint, in: session, editing: editing)
        let inspecting = Task {
            await report.wait()
            reportOpened.fulfill()
        }
        await fulfillment(of: [reportStarted, reportOpened], timeout: 5)
        XCTAssertEqual(session.dataEditor?.target, .entities)
        XCTAssertEqual(session.dataEditor?.id, report.returnContext)
        XCTAssertEqual(report.inspectedHint, hint.id)
        await reportReader.release()
        await inspecting.value
        await editing.waitForSelection()
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    private func document() -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory/selection-entity-shape")) { _ in nil }
    }

    private func entity(sleeping: Bool = true, identified: Bool = true, marker: Int64 = 9_007_199_254_740_993) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:villager"),
            "Pos": .list(type: 6, [.double(3.5), .double(64.6875), .double(5.5)]), "Foreign": .long(marker),
        ]
        if identified { fields["UUID"] = .ints([1, 2, 3, sleeping ? 4 : 5]) }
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
