import Document
import Formats
import Synchronization
import Voxel
import WorldModel
import XCTest

final class SelectedEntityDataTests: XCTestCase {
    func testSharedFlagsPreserveMixedTypesAndForeignDataAndDoNotInventOtherProperties() throws {
        let root = try SNBT.decode(
            "{Entities:[{id:'minecraft:horse',Pos:[0d,1d,0d],Silent:1s,Health:13f,Foreign:99L},{id:'minecraft:horse',Pos:[1d,1d,0d],Silent:0b,Health:7f,Foreign:100L}]}"
        )
        let fields = try NBTProperties.sharedEntityFlags(root, dataVersion: 3955)
        XCTAssertEqual(fields.count, 7)
        XCTAssertFalse(fields.contains { $0.title == "Health" || $0.title == "Position X" || $0.title == "Name" })
        let silent = try XCTUnwrap(fields.first { $0.path.last == .key("Silent") })
        XCTAssertTrue(silent.mixed)
        XCTAssertEqual(silent.text, "")
        XCTAssertEqual(try NBTProperties.replacing(root, property: silent, text: ""), root)
        let updated = try NBTProperties.replacing(root, property: silent, text: "1")
        let nodes = try XCTUnwrap(updated["Entities"]?.items)
        XCTAssertEqual(nodes[0]["Silent"], .short(1))
        XCTAssertEqual(nodes[1]["Silent"], .byte(1))
        for (index, node) in nodes.enumerated() {
            XCTAssertEqual(node["Foreign"], root["Entities"]?.items[index]["Foreign"])
            XCTAssertEqual(node["Health"], root["Entities"]?.items[index]["Health"])
            XCTAssertNil(node["NoAI"])
        }
        XCTAssertThrowsError(try NBTProperties.replacing(root, property: silent, text: "2"))
        XCTAssertThrowsError(try NBTProperties.replacing(updated, property: silent, text: "0"))
    }

    func testUnsupportedAndEmptySetsHaveNoFakeIndividualForm() throws {
        let root = try SNBT.decode("{Entities:[{id:'minecraft:horse',Pos:[0d,0d,0d]},{id:'example:machine',Pos:[1d,0d,0d]}]}")
        XCTAssertTrue(try NBTProperties.sharedEntityFlags(root, dataVersion: 3955).isEmpty)
        XCTAssertTrue(try NBTProperties.sharedEntityFlags(.compound(["Entities": .list(type: 10, [])]), dataVersion: 3955).isEmpty)
        XCTAssertThrowsError(try NBTProperties.sharedEntityFlags(.compound([:]), dataVersion: 3955))
        XCTAssertThrowsError(try NBTProperties.sharedEntityFlags(.compound(["Entities": .int(1)]), dataVersion: 3955))
        XCTAssertThrowsError(try NBTProperties.sharedEntityFlags(.compound(["Entities": .list(type: 3, [.int(1)])]), dataVersion: 3955))
        let modern = try SNBT.decode("{Entities:[{id:'minecraft:horse',Pos:[0d,0d,0d]},{id:'minecraft:cow',Pos:[1d,0d,0d]}]}")
        XCTAssertTrue(try NBTProperties.sharedEntityFlags(modern, dataVersion: 4786).isEmpty)
    }

    func testThirtyTwoDistantTargetsReadOnlyTheirContainersAndEditAsOneHistoryEntry() async throws {
        let passenger = try entity(999, x: 0.5)
        let selected = try (0..<32).map { index in
            let source = try entity(Int32(index + 1), x: Double(index * 900_000) + 0.5)
            guard index == 0, case .compound(var data) = source.data else { return source }
            data["Passengers"] = .list(type: 10, [passenger.data])
            return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(data)]), dataVersion: 3955).first)
        }
        let neighbour = try entity(100, x: 1.5)
        let columns = try Dictionary(
            uniqueKeysWithValues: selected.enumerated().map { index, entity in
                let address = ColumnAddress(x: index * 900_000 / 16, z: 0)
                let roots = [entity.data] + (index == 0 ? [neighbour.data] : [])
                let entities = try WorldEntity.read(.list(type: 10, roots), dataVersion: 3955)
                return (
                    address,
                    ChunkColumn(
                        address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities
                    )
                )
            })
        let reads = Mutex<Set<ColumnAddress>>([])
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/selected-entity-data")) { address in
            _ = reads.withLock { $0.insert(address) }
            return columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let group = try EntitySelection(selected)
        XCTAssertThrowsError(try group.bounds.validateEdit())
        let request = SelectionRequest(selection: group.bounds, group: group)
        let captured = try await document.readEntities(request)
        XCTAssertEqual(captured.entities.count, 32)
        XCTAssertEqual(reads.withLock { $0 }, Set(columns.keys))
        let roots = try EntityTree.translated(captured.entities, by: group.bounds.lower.vector, dataVersion: captured.dataVersion, scope: .entity)
        let baseline = NBT.compound(["Entities": .list(type: 10, roots)])
        let flag = try XCTUnwrap(NBTProperties.sharedEntityFlags(baseline, dataVersion: 3955).first { $0.path.last == .key("Silent") })
        let updated = try NBTProperties.replacing(baseline, property: flag, text: "1")
        let edit = try EntityNBTEdit(original: captured, request: request, text: SNBT.encode(updated), baseline: SNBT.encode(baseline), remove: false)
        _ = try await document.edit(edit.proposal.validatedEdits(), label: edit.proposal.label, id: UUID())
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        for (address, original) in columns {
            let loaded = try await document.column(address)
            let current = try XCTUnwrap(loaded)
            XCTAssertEqual(current.sections, original.sections)
            for node in current.entities {
                if EntityIdentity(node.data) == EntityIdentity(neighbour.data) {
                    XCTAssertEqual(node, neighbour)
                } else if EntityIdentity(node.data) == EntityIdentity(passenger.data) {
                    XCTAssertEqual(node.data, passenger.data)
                } else {
                    XCTAssertEqual(node.data["Silent"], .short(1))
                    XCTAssertEqual(node.data["Foreign"], .list(type: 4, [.long(99)]))
                    if EntityIdentity(node.data) == EntityIdentity(selected[0].data) {
                        XCTAssertEqual(node.data["Passengers"], .list(type: 10, [passenger.data]))
                    }
                }
            }
        }
        _ = try await document.undo(id: UUID())
        for (address, original) in columns {
            let current = try await document.column(address)
            XCTAssertEqual(current?.entities, original.entities)
        }
        XCTAssertEqual(reads.withLock { $0 }, Set(columns.keys))
    }

    func testGroupRawCannotSubstituteAnotherUUIDOrAddAnUnselectedRoot() async throws {
        let first = try entity(1, x: 0.5)
        let second = try entity(2, x: 1.5)
        let other = try entity(3, x: 2.5)
        let group = try EntitySelection([first, second])
        let request = SelectionRequest(selection: group.bounds, group: group)
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [first, second, other])
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/group-scope")) { _ in DocumentSource(column: column, digest: Data([1])) }
        let captured = try await document.readEntities(request)
        for roots in [[first.data, other.data], [first.data], [first.data, second.data, other.data]] {
            let text = try SNBT.encode(.compound(["Entities": .list(type: 10, roots)]))
            XCTAssertThrowsError(try EntityNBTEdit(original: captured, request: request, text: text, baseline: nil, remove: false))
        }
        let result = try await document.column(column.address)
        XCTAssertEqual(result?.entities, column.entities)
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
    }

    func testSelectedInventoryNeverEnumeratesPassengersAndKeepsEquipmentOnTheSameOwner() throws {
        let root = try SNBT.decode("{Entities:[{id:'minecraft:horse',Pos:[0d,0d,0d],Items:[],Passengers:[{id:'minecraft:chest_minecart',Items:[]}]}]}")
        let selected = try InventoryTargets.read(root, entities: true, includeEquipment: true, includingPassengers: false)
        XCTAssertFalse(selected.isEmpty)
        XCTAssertTrue(selected.allSatisfy { $0.path == [.key("Entities"), .index(0)] })
        XCTAssertFalse(selected.contains { $0.owner.contains("#") })
        let all = try InventoryTargets.read(root, entities: true, includeEquipment: true)
        XCTAssertGreaterThan(all.count, selected.count)
    }

    private func entity(_ id: Int32, x: Double) throws -> WorldEntity {
        try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:horse"), "UUID": .ints([0, 0, 0, id]),
                            "Pos": .list(type: 6, [.double(x), .double(1), .double(0.5)]), "Silent": .short(0),
                            "Foreign": .list(type: 4, [.long(99)]),
                        ])
                    ]), dataVersion: 3955
            ).first)
    }
}
