import Document
import Editing
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class EntityNBTTargetTests: XCTestCase {
    func testPreviewChangesOnlyTheSelectedEntityAndKeepsNeighborsThroughUndoRedoAndSave() async throws {
        try await verifySelectedEntity(immediate: false)
    }

    func testImmediateChangesOnlyTheSelectedEntityAndKeepsNeighborsThroughUndoRedoAndSave() async throws {
        try await verifySelectedEntity(immediate: true)
    }

    func testSelectedEntityBatchPositionUsesDocumentCoordinates() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let editing = EditingSession(document: document) { _ in }
        editing.brushModel.applyImmediately = true
        let values = try WorldEntity.read(.list(type: 10, [fixture.parent]), dataVersion: 3955)
        editing.select(try XCTUnwrap(values.first))
        editing.objectModel.nbtPath = "Pos[0]"
        editing.objectModel.nbtValue = "12.5d"
        editing.proposeNBTBatch()
        await editing.waitForAction()
        let column = try await document.column(SaveWorldFixture.first)
        let roots = try EntityTree.roots(XCTUnwrap(column).entities)
        XCTAssertEqual(roots.first?["Pos"]?.items.first, .double(12.5))
        XCTAssertEqual(roots.first?["Passengers"], fixture.parent["Passengers"])
        XCTAssertEqual(editing.selectedEntity?.position.x, 12.5)
        await editing.finish()
    }

    func testAnExplicitPassengerPathChangesOnlyThatPath() throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [],
            entities: [fixture.parent], entityScope: .entity)
        let result = try NBTEditing.replacing(
            source, path: "Passengers[0].test:passenger.long", literal: "42L", includingPassengers: false)
        let expected = try NBTPath("Passengers[0].test:passenger.long").replacing(in: fixture.parent, with: .long(42))
        XCTAssertEqual(result.entities, [expected])
        XCTAssertEqual(result.entities?.first?["test:entity"], SaveWorldFixture.typed)
    }

    private func verifySelectedEntity(immediate: Bool) async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        var parent = try SaveWorldFixture.fields(fixture.parent)
        parent["Health"] = .float(10)
        var child = try SaveWorldFixture.fields(XCTUnwrap(parent["Passengers"]?.items.first))
        child["Health"] = .float(10)
        parent["Passengers"] = .list(type: 10, [.compound(child)])
        var neighbor = parent
        neighbor["UUID"] = .ints([91, 92, 93, 94])
        neighbor["Pos"] = .list(type: 6, [.double(3.75), .double(2), .double(3.5)])
        neighbor["Passengers"] = .list(type: 10, [])
        let original = [NBT.compound(parent), .compound(neighbor)]
        var container = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
        container["Entities"] = .list(type: 10, original)
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(container))], to: fixture.world.appendingPathComponent("entities"))
        let terrain = try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca"))
        let document = fixture.document()
        let editing = EditingSession(document: document) { _ in }
        editing.brushModel.applyImmediately = immediate
        let values = try WorldEntity.read(.list(type: 10, original), dataVersion: 3955)
        editing.select(try XCTUnwrap(values.first))
        editing.objectModel.nbtPath = "Health"
        editing.objectModel.nbtValue = "1f"
        editing.proposeNBTBatch()
        await editing.waitForAction()
        if !immediate {
            try await assertRoots(document, equal: original)
            XCTAssertEqual(editing.preview?.displayedEntity?.data["Health"], .float(1))
            XCTAssertEqual(editing.preview?.displayedEntity?.data["Passengers"]?.items.first?["Health"], .float(10))
            editing.apply()
            await editing.waitForAction()
        }
        parent["Health"] = .float(1)
        let expected = [NBT.compound(parent), .compound(neighbor)]
        try await assertRoots(document, equal: expected)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.selectedEntity?.data, expected.first)
        XCTAssertEqual(try fixture.root(folder: "entities"), .compound(container))
        editing.undo()
        await editing.waitForAction()
        try await assertRoots(document, equal: original)
        editing.redo()
        await editing.waitForAction()
        try await assertRoots(document, equal: expected)
        _ = try await document.save()
        let reopened = fixture.document()
        try await assertRoots(reopened, equal: expected)
        XCTAssertEqual(try fixture.root(folder: "entities")["test:root"], SaveWorldFixture.typed)
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca")), terrain)
        XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
        await editing.finish()
    }

    private func assertRoots(_ document: WorldDocument, equal expected: [NBT], file: StaticString = #filePath, line: UInt = #line) async throws {
        let column = try await document.column(SaveWorldFixture.first)
        XCTAssertEqual(try EntityTree.roots(XCTUnwrap(column).entities), expected, file: file, line: line)
    }
}
