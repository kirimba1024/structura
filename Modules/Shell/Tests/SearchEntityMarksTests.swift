import Document
import Editing
import Formats
import Foundation
import Inspection
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SearchEntityMarksTests: XCTestCase {
    func testTwoInventorySlotsShareOneMarkAndKeepTheirInspectPaths() async throws {
        let search = try await find([container(1, slots: 2)])
        let rows = try XCTUnwrap(search.result?.matches)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.compactMap { $0.item?.pathText }), ["Items[0]", "Items[1]"])
        XCTAssertTrue(search.canMarkPage)
        search.markPage()
        XCTAssertEqual(search.marked.count, 1)
        XCTAssertEqual(search.markedEntities.count, 1)
        XCTAssertTrue(rows.allSatisfy(search.isMarked))
        XCTAssertFalse(search.canMarkPage)
        for row in rows {
            search.chosen = row
            XCTAssertEqual(search.chosen?.item?.pathText, row.item?.pathText)
        }
        search.toggleMark(rows[1])
        XCTAssertTrue(search.marked.isEmpty)
        XCTAssertTrue(rows.allSatisfy { !search.isMarked($0) })
        search.toggleMark(rows[0])
        XCTAssertEqual(try EntitySelection(search.markedEntities).entities.count, 1)
    }

    func testCreatureAndInventoryResultsShareTheMark() async throws {
        let search = try await find([container(1, slots: 2)], kinds: [.creatures, .inventory])
        let rows = try XCTUnwrap(search.result?.matches)
        XCTAssertEqual(rows.count, 3)
        let creature = try XCTUnwrap(rows.first { $0.item == nil })
        let item = try XCTUnwrap(rows.first { $0.item != nil })
        search.toggleMark(creature)
        XCTAssertTrue(search.isMarked(item))
        XCTAssertEqual(search.markedEntities.count, 1)
        search.toggleMark(item)
        XCTAssertFalse(search.isMarked(creature))
        XCTAssertTrue(search.marked.isEmpty)
    }

    func testOneEntityAcrossPagesDoesNotSpendTheGroupLimit() async throws {
        let search = try await find([container(1, slots: 70)])
        XCTAssertEqual(search.result?.matches.count, 70)
        XCTAssertEqual(search.pageCount, 2)
        search.markPage()
        XCTAssertEqual(search.marked.count, 1)
        search.turnPage(1)
        XCTAssertTrue(search.rows.allSatisfy(search.isMarked))
        XCTAssertFalse(search.canMarkPage)
        let row = try XCTUnwrap(search.rows.first)
        search.toggleMark(row)
        XCTAssertTrue(search.marked.isEmpty)
        search.markPage()
        search.turnPage(-1)
        XCTAssertTrue(search.rows.allSatisfy(search.isMarked))
        search.clearMarks()
        XCTAssertTrue(search.markedEntities.isEmpty)
    }

    func testThirtyTwoDistinctEntitiesFitAndThirtyThirdRefusesWithoutChangingMarks() async throws {
        for count in [32, 33] {
            let search = try await find((1...count).map { container($0, slots: count == 32 ? 3 : 2) })
            search.markPage()
            search.turnPage(1)
            if count == 32 {
                XCTAssertTrue(search.canMarkPage)
                search.markPage()
                XCTAssertEqual(search.marked.count, 32)
                XCTAssertEqual(try EntitySelection(search.markedEntities).entities.count, 32)
                XCTAssertTrue(search.rows.allSatisfy(search.isMarked))
            } else {
                let before = search.marked
                XCTAssertEqual(before.count, 32)
                XCTAssertFalse(search.canMarkPage)
                let extra = try XCTUnwrap(search.rows.first)
                XCTAssertFalse(search.canToggleMark(extra))
                search.markPage()
                search.toggleMark(extra)
                XCTAssertEqual(search.marked, before)
                search.turnPage(-1)
                search.toggleMark(try XCTUnwrap(search.rows.first))
                search.turnPage(1)
                XCTAssertTrue(search.canMarkPage)
                search.markPage()
                XCTAssertEqual(search.marked.count, 32)
                XCTAssertTrue(search.rows.allSatisfy(search.isMarked))
            }
        }
    }

    func testVehicleAndPassengerRemainSeparateAndKeepTheSelectionCompatibilityCheck() async throws {
        let child = container(2, slots: 1, kind: "zombie")
        guard case .compound(var fields) = container(1, slots: 1, kind: "boat") else { return XCTFail("Expected a compound") }
        fields["Passengers"] = .list(type: 10, [child])
        let search = try await find([.compound(fields)], kinds: [.creatures, .inventory])
        search.markPage()
        XCTAssertEqual(search.marked.count, 2)
        XCTAssertEqual(search.markedEntities.count, 2)
        XCTAssertThrowsError(try EntitySelection(search.markedEntities)) {
            XCTAssertTrue($0.localizedDescription.contains("vehicle or its passengers"))
        }
        let unknown = try await find(
            [.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(2), .double(2), .double(2)])])], kinds: [.creatures])
        let invalid = try XCTUnwrap(unknown.rows.first)
        XCTAssertFalse(unknown.canToggleMark(invalid))
        unknown.markPage()
        XCTAssertTrue(unknown.marked.isEmpty)
    }

    func testMarkedContainersMoveOrDeleteOnceAndKeepSavedUndoRedo() async throws {
        for removing in [false, true] {
            for immediate in [false, true] {
                let first = container(1, slots: 2)
                let second = container(2, slots: 2)
                let unmarked = container(3, slots: 0, kind: "pig")
                let fixture = try ScenarioFixture(size: SIMD3(48, 8, 8), entities: [first, second, unmarked])
                defer { fixture.remove() }
                let document = try await fixture.document()
                let editing = EditingSession(document: document) { _ in }
                editing.setApplyImmediately(immediate)
                let search = editing.search
                search.kind = .inventory
                search.text = "diamond"
                search.find(selection: nil, cells: nil, center: .zero)
                await search.waitUntilIdle()
                XCTAssertEqual(search.result?.matches.count, 4)
                search.markPage()
                XCTAssertEqual(search.marked.count, 2)
                try await editing.selectEntities(search.markedEntities)
                let group = try XCTUnwrap(editing.selectedGroup)
                XCTAssertEqual(group.entities.count, 2)
                if removing {
                    editing.deleteSelection()
                } else {
                    editing.moveEntityGroup(to: group.bounds.lower + SIMD3(16, 0, 0))
                    editing.finishEntityGroupMove()
                }
                await editing.waitForAction()
                await editing.previewWork.wait()
                if !immediate {
                    XCTAssertNotNil(editing.preview, editing.previewDetail)
                    editing.apply()
                    await editing.waitForAction()
                }
                let history = await document.history()
                XCTAssertEqual(history.entries.count, 1)
                var accepted: [EntityIdentity: NBT]?
                for stage in ["save", "undo", "redo"] {
                    if stage == "undo" {
                        editing.undo()
                        await editing.waitForAction()
                    }
                    if stage == "redo" {
                        editing.redo()
                        await editing.waitForAction()
                    }
                    _ = try await document.save()
                    let saved = try StructureSource(file: fixture.file).clipboard
                    let roots = try XCTUnwrap(EntityIdentity.indexed(saved.entities ?? []))
                    XCTAssertEqual(saved.indices, fixture.value.indices)
                    XCTAssertEqual(saved.objects, fixture.value.objects)
                    XCTAssertEqual(roots[try XCTUnwrap(EntityIdentity(unmarked))], unmarked)
                    XCTAssertEqual(roots.count, removing && stage != "undo" ? 1 : 3)
                    for source in [first, second] {
                        let result = roots[try XCTUnwrap(EntityIdentity(source))]
                        if removing && stage != "undo" {
                            XCTAssertNil(result)
                            continue
                        }
                        let node = try XCTUnwrap(result)
                        XCTAssertEqual(node["Items"], source["Items"])
                        XCTAssertEqual(node["Foreign"], source["Foreign"])
                        let position = try EntityTree.position(source) + (stage == "undo" ? SIMD3<Double>.zero : SIMD3(16, 0, 0))
                        XCTAssertEqual(try EntityTree.position(node), position)
                    }
                    if stage == "save" { accepted = roots }
                    if stage == "redo" { XCTAssertEqual(roots, accepted) }
                }
                await editing.finish()
            }
        }
    }

    private func container(_ id: Int, slots: Int, kind: String = "chest_minecart") -> NBT {
        .compound([
            "id": .string("minecraft:" + kind), "UUID": .ints([0, 0, 0, Int32(id)]),
            "Pos": .list(type: 6, [.double(Double(id) + 0.5), .double(2), .double(2.5)]),
            "Items": .list(type: 10, (0..<slots).map { .compound(["id": .string("minecraft:diamond"), "count": .int(1), "Slot": .byte(Int8($0))]) }),
            "Foreign": .long(9_007_199_254_740_993),
        ])
    }

    private func find(_ roots: [NBT], kinds: Set<ObjectSearchKind> = [.inventory]) async throws -> ObjectSearchSession {
        let entities = try WorldEntity.read(.list(type: 10, roots), dataVersion: 3955)
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
        let document = WorldDocument(
            world: URL(fileURLWithPath: "/in-memory/search-marks-" + UUID().uuidString),
            bounds: BlockSelection(.zero, .init(x: 47, y: 7, z: 7))
        ) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let search = ObjectSearchSession(document: document)
        search.kinds = kinds
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        return search
    }
}
