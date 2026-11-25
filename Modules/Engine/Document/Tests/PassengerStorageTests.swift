import Document
import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

final class PassengerStorageTests: XCTestCase {
    func testNestedPassengersKeepTheRootContainerAcrossCoordinateChunks() async throws {
        for (vehicleX, childX, grandchildX, ownerX) in [(15.75, 16.25, 32.25, 0), (-0.25, 0.25, 16.25, -1)] {
            let grandchild = node(3, x: grandchildX)
            let child = node(2, x: childX, passengers: [grandchild])
            let vehicle = node(1, x: vehicleX, passengers: [child])
            let values = try WorldEntity.read(.list(type: 10, [vehicle]), dataVersion: 3955)
            XCTAssertNil(values[0].containerColumn)
            XCTAssertEqual(values[1].containerColumn, ColumnAddress(x: ownerX, z: 0))
            XCTAssertEqual(values[2].containerColumn, ColumnAddress(x: ownerX, z: 0))
            let owner = ColumnAddress(x: ownerX, z: 0)
            let column = ChunkColumn(address: owner, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: values)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/passenger-owner")) { address in
                address == owner ? DocumentSource(column: column, digest: Data([1])) : nil
            }
            for selected in values.dropFirst() {
                let point = try EntityTree.block(selected.data)
                let request = SelectionRequest(selection: BlockSelection(point, point), entity: selected)
                let captured = try await document.readSelection(request)
                let sparse = try await document.readEntities(request)
                XCTAssertEqual(sparse.entities, captured.value.entities)
                XCTAssertEqual(sparse.dependencies, captured.dependencies)
                let restored = try EntityTree.translated(
                    captured.value.entities ?? [], by: point.vector, dataVersion: captured.value.dataVersion, scope: .entity)
                XCTAssertEqual(restored, [selected.data])
                XCTAssertTrue(request.dependencyBounds.columns.contains(owner))
            }
            let encoded = try JSONEncoder().encode(values)
            XCTAssertEqual(try JSONDecoder().decode([WorldEntity].self, from: encoded), values)
            XCTAssertEqual(try EntityTree.roots(values), [vehicle])
        }
    }

    func testChangingTheVehicleContainerInvalidatesTheCapturedPassenger() async throws {
        let child = node(2, x: 16.25)
        let vehicle = node(1, x: 15.75, passengers: [child])
        let values = try WorldEntity.read(.list(type: 10, [vehicle]), dataVersion: 3955)
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: values)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/passenger-dependencies")) { address in
            address == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        let point = try EntityTree.block(child)
        let request = SelectionRequest(selection: BlockSelection(point, point), entity: values[1])
        let captured = try await document.readSelection(request)
        let changed = try NBTPath("Health").replacing(in: vehicle, with: .float(1))
        let after = try XCTUnwrap(WorldEntity.read(.list(type: 10, [changed]), dataVersion: 3955).first)
        let plan = EntityTransformPlan(before: values[0], after: after, label: "Change vehicle")
        _ = try await document.edit(plan.edits(), label: plan.label, id: UUID())
        let current = await document.matches(captured.dependencies, in: request.dependencyBounds)
        XCTAssertFalse(current)
    }

    func testPlacementMoveUpdatesAPassengerInItsOriginalContainer() async throws {
        for (vehicleX, childX) in [(15.75, 16.25), (-0.25, 0.25)] {
            let child = node(2, x: childX)
            let neighbor = node(3, x: vehicleX)
            let vehicle = node(1, x: vehicleX, passengers: [child, neighbor])
            let values = try WorldEntity.read(.list(type: 10, [vehicle]), dataVersion: 3955)
            let owner = try EntityTree.block(vehicle).column
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/passenger-move")) { address in
                let column = ChunkColumn(
                    address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0,
                    entities: address == owner ? values : [])
                return DocumentSource(column: column, digest: Data([1]))
            }
            let passenger = values[1]
            XCTAssertNotNil(passenger.vehicle)
            var pose = EntityPose(passenger)
            pose.position += SIMD3(2, 0, 0)
            let transformed = try EntityTransform.applying(pose, to: passenger)
            XCTAssertEqual(transformed.vehicle, passenger.vehicle)
            XCTAssertEqual(EntityTransform.aligned(passenger).vehicle, passenger.vehicle)
            XCTAssertEqual(try EntitySelection([passenger]).moved(by: .init(2, 0, 0)).entities[0].vehicle, passenger.vehicle)
            XCTAssertEqual(EntityTransformPlan(before: passenger, after: transformed, label: "Move passenger").after.vehicle, passenger.vehicle)
            let point = try EntityTree.block(child)
            let request = SelectionRequest(selection: BlockSelection(point, point), entity: values[1])
            let captured = try await document.readSelection(request)
            let plan = try PlacementPlan(clipboard: captured.value, origin: point, source: captured, blocks: false)
                .movingEntity(to: values[1].position + SIMD3(2, 0, 0))
            let prepared = try await document.prepareEdit(plan.edits(), label: "Move passenger")
            let before = try await document.column(owner)
            XCTAssertEqual(before?.entities, values)
            _ = try await document.apply(prepared.edit, id: UUID())
            let updatedColumn = try await document.column(owner)
            let current = try XCTUnwrap(updatedColumn)
            let roots = try EntityTree.roots(current.entities)
            XCTAssertEqual(roots.count, 1)
            XCTAssertEqual(roots.first?["Passengers"]?.items.count, 2)
            XCTAssertEqual(roots.first?["Passengers"]?.items.last, neighbor)
            let movedPassenger = try XCTUnwrap(current.entities.first { EntityIdentity($0.data) == EntityIdentity(child) })
            XCTAssertEqual(movedPassenger.position.x, childX + 2)
            XCTAssertEqual(movedPassenger.vehicle, passenger.vehicle)
            let coordinates = try await document.column(point.column)
            XCTAssertTrue(coordinates?.entities.isEmpty == true)
            _ = try await document.undo(id: UUID())
            let undone = try await document.column(owner)
            XCTAssertEqual(undone?.entities, values)
            _ = try await document.redo(id: UUID())
            let redone = try await document.column(owner)
            XCTAssertEqual(redone?.entities, current.entities)
        }
    }

    private func node(_ id: Int32, x: Double, passengers: [NBT] = []) -> NBT {
        var fields: [String: NBT] = [
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, id]), "Health": .float(10),
            "Pos": .list(type: 6, [.double(x), .double(1), .double(1.5)]),
            "mod:typed": .long(9_007_199_254_740_993),
        ]
        if !passengers.isEmpty { fields["Passengers"] = .list(type: 10, passengers) }
        return .compound(fields)
    }
}
