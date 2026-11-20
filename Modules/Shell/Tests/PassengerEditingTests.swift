import Document
import Editing
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class PassengerEditingTests: XCTestCase {
    func testPassengerNBTKeepsItsVehicleAndNeighborThroughApplyUndoRedoAndSave() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let vehicle = try installVehicle(fixture)
        let document = fixture.document()
        let editing = EditingSession(document: document) { _ in }
        editing.brushModel.applyImmediately = false
        let values = try WorldEntity.read(.list(type: 10, [vehicle]), dataVersion: 3955)
        let passenger = values[1]
        editing.selectCreature(passenger)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectedEntity, passenger)
        editing.objectModel.nbtPath = "Health"
        editing.objectModel.nbtValue = "1f"
        editing.proposeNBTBatch()
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.displayedEntity?.containerColumn, SaveWorldFixture.first)
        XCTAssertEqual(editing.preview?.displayedEntity?.vehicle, passenger.vehicle)
        editing.apply()
        await editing.waitForAction()
        let expected = try NBTPath("Passengers[0].Health").replacing(in: vehicle, with: .float(1))
        try await assertVehicle(document, expected)
        XCTAssertEqual(editing.selectedEntity?.containerColumn, SaveWorldFixture.first)
        XCTAssertEqual(editing.selectedEntity?.vehicle, passenger.vehicle)
        editing.undo()
        await editing.waitForAction()
        try await assertVehicle(document, vehicle)
        editing.redo()
        await editing.waitForAction()
        try await assertVehicle(document, expected)
        _ = try await document.save()
        try await assertVehicle(fixture.document(), expected)
        XCTAssertEqual(try fixture.root(folder: "entities")["test:root"], SaveWorldFixture.typed)
        await editing.finish()
    }

    func testDeletingASelectedPassengerKeepsTheVehicleAndItsForeignNBT() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let vehicle = try installVehicle(fixture)
        let document = fixture.document()
        let editing = EditingSession(document: document) { _ in }
        editing.brushModel.applyImmediately = true
        let values = try WorldEntity.read(.list(type: 10, [vehicle]), dataVersion: 3955)
        editing.select(values[1])
        editing.deleteSelection()
        await editing.waitForAction()
        let expected = try NBTPath("Passengers").replacing(in: vehicle, with: .list(type: 10, []))
        try await assertVehicle(document, expected)
        editing.undo()
        await editing.waitForAction()
        try await assertVehicle(document, vehicle)
        await editing.finish()
    }

    func testMovingAPassengerGroupPreservesTheContainerAndItsRelationship() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let vehicle = try installVehicle(fixture)
        let document = fixture.document()
        let values = try WorldEntity.read(.list(type: 10, [vehicle]), dataVersion: 3955)
        let before = try await document.captureEntities([values[1]])
        let moved = try before.moved(by: SIMD3(1, 0, 0))
        XCTAssertEqual(moved.entities[0].containerColumn, SaveWorldFixture.first)
        let plan = EntityGroupEdit(before: before, after: moved)
        _ = try await document.edit(plan.edits(), label: plan.label, id: UUID())
        let expected = try NBTPath("Passengers[0].Pos[0]").replacing(in: vehicle, with: .double(17.25))
        try await assertVehicle(document, expected)
        let current = try await document.captureEntities(moved.entities)
        XCTAssertEqual(current, moved)
        _ = try await document.undo(id: UUID())
        try await assertVehicle(document, vehicle)
    }

    private func installVehicle(_ fixture: SaveWorldFixture) throws -> NBT {
        var parent = try SaveWorldFixture.fields(fixture.parent)
        parent["Pos"] = .list(type: 6, [.double(15.75), .double(2), .double(1.5)])
        var child = try SaveWorldFixture.fields(XCTUnwrap(parent["Passengers"]?.items.first))
        child["Pos"] = .list(type: 6, [.double(16.25), .double(2), .double(1.5)])
        child["Health"] = .float(10)
        parent["Passengers"] = .list(type: 10, [.compound(child)])
        var root = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
        root["Entities"] = .list(type: 10, [.compound(parent)])
        let adjacent: NBT = .compound([
            "DataVersion": .int(3955), "Position": .ints([1, 0]), "Entities": .list(type: 10, [neighborNode]), "test:neighbor": SaveWorldFixture.typed,
        ])
        try AnvilWriter.write(
            [SaveWorldFixture.first: NBTWriter.encode(.compound(root)), SaveWorldFixture.neighbor: NBTWriter.encode(adjacent)],
            to: fixture.world.appendingPathComponent("entities"))
        return .compound(parent)
    }

    private var neighborNode: NBT {
        .compound([
            "id": .string("minecraft:cow"), "UUID": .ints([91, 92, 93, 94]), "Health": .float(10),
            "Pos": .list(type: 6, [.double(16.75), .double(2), .double(1.5)]), "mod:typed": SaveWorldFixture.typed,
        ])
    }

    private func assertVehicle(_ document: WorldDocument, _ expected: NBT, file: StaticString = #filePath, line: UInt = #line) async throws {
        let column = try await document.column(SaveWorldFixture.first)
        XCTAssertEqual(try EntityTree.roots(XCTUnwrap(column).entities), [expected], file: file, line: line)
        let neighbor = try await document.column(SaveWorldFixture.neighbor)
        XCTAssertEqual(try EntityTree.roots(XCTUnwrap(neighbor).entities), [neighborNode], file: file, line: line)
    }
}
