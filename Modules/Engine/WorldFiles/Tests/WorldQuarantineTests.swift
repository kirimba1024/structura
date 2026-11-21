import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class WorldQuarantineTests: XCTestCase {
    func testClearingHistoryThenEditingAnotherRegionKeepsThePendingRemoval() async throws {
        let fixture = try QuarantineFixture(.nonFiniteEntity)
        defer { fixture.remove() }
        let document = fixture.document()
        let source = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first))
        let record = try XCTUnwrap(source.column.quarantined?.first)
        let prepared = try await document.prepareQuarantineRemoval(record)
        let applied = try await document.apply(prepared, id: UUID())
        XCTAssertNotNil(applied)
        let snapshot = await document.snapshot()
        let cleared = try await document.clearHistory(revision: snapshot.revision, id: UUID())
        XCTAssertTrue(cleared.entries.isEmpty)
        let point = SaveWorldFixture.distant
        let continued = try await document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
        XCTAssertEqual(continued.changedBlocks, 1)
        let saved = try await document.save()
        XCTAssertEqual(saved.view.stateDigest, continued.view.stateDigest)
        let first = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first))
        let second = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.second))
        XCTAssertTrue(first.column.quarantined?.isEmpty != false)
        XCTAssertEqual(second.column.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass)
        let status = await document.status()
        let history = await document.history()
        XCTAssertFalse(status.isDirty)
        XCTAssertEqual(history.entries.count, 1)
    }

    func testReadOnlyEntityVersionsRejectExplicitRemovalBeforeHistoryChanges() async throws {
        for version: NBT? in [nil, .string("unknown"), .double(3955), .int(0), .int(5000)] {
            let fixture = try QuarantineFixture(.mismatchedPosition)
            defer { fixture.remove() }
            var fields = try SaveWorldFixture.fields(fixture.base.root(folder: "entities"))
            fields["DataVersion"] = version
            try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(fields))], to: fixture.base.world.appendingPathComponent("entities"))
            let bytes = try Data(contentsOf: fixture.base.world.appendingPathComponent("entities/r.0.0.mca"))
            let source = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first))
            let record = try XCTUnwrap(source.column.quarantined?.first)
            let document = fixture.document()
            do {
                _ = try await document.prepareQuarantineRemoval(record)
                XCTFail("A read-only container entered preview")
            } catch { XCTAssertTrue(error.localizedDescription.contains("DataVersion"), error.localizedDescription) }
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            XCTAssertEqual(try Data(contentsOf: fixture.base.world.appendingPathComponent("entities/r.0.0.mca")), bytes)
        }
    }

    func testExplicitRemovalSaveUndoAndRedoPreserveEveryOtherRawRecord() async throws {
        for fault in QuarantineFixture.Fault.allCases where fault != .manyEntities {
            let fixture = try QuarantineFixture(fault)
            defer { fixture.remove() }
            let document = fixture.document()
            let source = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first))
            let record = try XCTUnwrap(source.column.quarantined?.last, fixture.label)
            let disk = try Data(contentsOf: fixture.base.world.appendingPathComponent("region/r.0.0.mca"))
            let prepared = try await document.prepareQuarantineRemoval(record)
            let before = await document.status()
            XCTAssertFalse(before.isDirty)
            XCTAssertFalse(before.canUndo)
            let result = try await document.apply(prepared, id: UUID())
            let applied = try XCTUnwrap(result)
            XCTAssertEqual(applied.changedBlocks, 0)
            XCTAssertEqual(try Data(contentsOf: fixture.base.world.appendingPathComponent("region/r.0.0.mca")), disk)
            let save = try await document.save()
            XCTAssertEqual(save.view.stateDigest, applied.view.stateDigest)
            try fixture.verifyRemoval(record)
            let undo = try await document.undo(id: UUID())
            let savedUndo = try await document.save()
            XCTAssertEqual(savedUndo.view.stateDigest, undo.view.stateDigest)
            try fixture.verifyOriginalRecords()
            let redo = try await document.redo(id: UUID())
            let savedRedo = try await document.save()
            XCTAssertEqual(savedRedo.view.stateDigest, redo.view.stateDigest)
            try fixture.verifyRemoval(record)
        }
    }

    func testChangedSourceRejectsRemovalEvenWhenTheDocumentReaderIsCached() async throws {
        let fixture = try QuarantineFixture(.nonFiniteEntity)
        defer { fixture.remove() }
        let source = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first))
        let record = try XCTUnwrap(source.column.quarantined?.first)
        let document = WorldDocument(world: fixture.base.world, persistence: fixture.backing) { _ in source }
        let prepared = try await document.prepareQuarantineRemoval(record)
        var fields = try SaveWorldFixture.fields(fixture.base.root(folder: "entities"))
        fields["external:change"] = .long(37)
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(fields))], to: fixture.base.world.appendingPathComponent("entities"))
        let changed = try Data(contentsOf: fixture.base.world.appendingPathComponent("entities/r.0.0.mca"))
        do {
            _ = try await document.apply(prepared, id: UUID())
            XCTFail("Stale source accepted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed on disk"), error.localizedDescription) }
        do {
            _ = try await document.prepareQuarantineRemoval(record)
            XCTFail("Stale source prepared")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed on disk"), error.localizedDescription) }
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(try Data(contentsOf: fixture.base.world.appendingPathComponent("entities/r.0.0.mca")), changed)
    }

    func testHealthyEntityEditsPreserveTheQuarantinedTree() async throws {
        let fixture = try QuarantineFixture(.nonFiniteEntity)
        defer { fixture.remove() }
        let source = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first))
        let record = try XCTUnwrap(source.column.quarantined?.first)
        let document = fixture.document()
        let area = BlockSelection(BlockPosition(x: 0, y: 0, z: 0), BlockPosition(x: 15, y: 15, z: 15))
        let edit = RegionEdit(selection: area, removingEntities: false, removeCreatures: true)
        _ = try await document.edit([edit], label: "Remove healthy creatures", id: UUID())
        _ = try await document.save()
        let saved = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first))
        XCTAssertTrue(saved.column.entities.isEmpty)
        XCTAssertEqual(saved.column.quarantined?.first?.payload, record.payload)
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        try fixture.verifyOriginalRecords()
    }

    func testHealthyBlocksCanBeEditedAndSavedWithoutDroppingMalformedRecords() async throws {
        for fault in QuarantineFixture.Fault.allCases {
            let fixture = try QuarantineFixture(fault)
            defer { fixture.remove() }
            try await verifyBlockSave(fixture)
        }
    }

    private func verifyBlockSave(_ fixture: QuarantineFixture) async throws {
        let source = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first), fixture.label)
        XCTAssertEqual(source.column.sections[0]?.state(1, 1, 1).name, "minecraft:stone", fixture.label)
        let document = fixture.document()
        let change = try await document.fill(fixture.selection, with: SaveWorldFixture.glass, id: UUID())
        XCTAssertEqual(change.changedBlocks, 1, fixture.label)
        let save = try await document.save()
        XCTAssertEqual(save.view.stateDigest, change.view.stateDigest, fixture.label)
        try fixture.verifySaved()
        let status = await document.status()
        XCTAssertFalse(status.isDirty, fixture.label)
        let undo = try await document.travel(to: 0, id: UUID())
        XCTAssertGreaterThan(undo.affected.count, 0, fixture.label)
        let savedUndo = try await document.save()
        XCTAssertEqual(savedUndo.view.stateDigest, undo.view.stateDigest, fixture.label)
        try fixture.verifySaved(undo: true)
    }
}

private final class QuarantineFixture: Sendable {
    enum Fault: CaseIterable, Sendable {
        case nonFiniteEntity, noncanonicalEntity, embeddedEntity, missingEntityID, deepPassengers, duplicateBlockEntity, foreignBlockEntity,
            legacyNamedBlockEntities, fractionalBlockEntity, mismatchedPosition, manyEntities
    }
    let base: SaveWorldFixture
    let fault: Fault
    let backing: DocumentPersistence
    let entityBytes: Data
    let blockRecords: [Data]
    let terrainPayload: Data
    let poiBytes: Data
    var blockPath: [String] { [fault == .legacyNamedBlockEntities ? "TileEntities" : "block_entities"] }
    let selection = BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point)
    var label: String { String(describing: fault) }

    init(_ fault: Fault) throws {
        self.fault = fault
        base = try SaveWorldFixture()
        backing = .world(base.world)
        var terrain = try SaveWorldFixture.fields(base.root())
        var entities = try SaveWorldFixture.fields(base.root(folder: "entities"))
        let item: NBT = .compound(["id": .string("minecraft:item"), "Pos": .list(type: 6, [.double(1), .double(2), .double(3)])])
        switch fault {
        case .nonFiniteEntity, .noncanonicalEntity, .embeddedEntity, .missingEntityID:
            var fields = try SaveWorldFixture.fields(item)
            if fault != .missingEntityID {
                fields["Pos"] = .list(type: 6, [.double(Double(bitPattern: 0x7ff8_0000_0000_0065)), .double(2), .double(3)])
            } else {
                fields["id"] = nil
            }
            if fault == .embeddedEntity {
                terrain["Entities"] = .list(type: 10, [.compound(fields)])
            } else {
                entities["Entities"] = .list(type: 10, [base.parent, .compound(fields)])
            }
        case .deepPassengers:
            var node = item
            for _ in 0..<32 {
                var parent = try SaveWorldFixture.fields(item)
                parent["Passengers"] = .list(type: 10, [node])
                node = .compound(parent)
            }
            entities["Entities"] = .list(type: 10, [base.parent, node])
        case .duplicateBlockEntity:
            let node = try XCTUnwrap(terrain["block_entities"]?.items.first)
            terrain["block_entities"] = .list(type: 10, [node, node])
        case .foreignBlockEntity, .legacyNamedBlockEntities, .fractionalBlockEntity:
            var node = try SaveWorldFixture.fields(XCTUnwrap(terrain["block_entities"]?.items.first))
            node["x"] = fault == .foreignBlockEntity ? .int(17) : .double(1.5)
            terrain["block_entities"] = .list(type: 10, [.compound(node)])
            if fault == .legacyNamedBlockEntities { terrain["TileEntities"] = terrain.removeValue(forKey: "block_entities") }
        case .mismatchedPosition: entities["Position"] = .ints([1, 0])
        case .manyEntities: entities["Entities"] = .list(type: 10, Array(repeating: item, count: 20_000))
        }
        let payload = try NBTWriter.encode(.compound(terrain))
        terrainPayload = payload
        poiBytes = try Data(contentsOf: base.world.appendingPathComponent("poi/r.0.0.mca"))
        try AnvilWriter.write([SaveWorldFixture.first: payload], to: base.world.appendingPathComponent("region"))
        let records = try XCTUnwrap(NBTListRecords.read(payload, at: [fault == .legacyNamedBlockEntities ? "TileEntities" : "block_entities"]))
        blockRecords = try (0..<records.count).map { try records.record($0) }
        var entityPayload = try NBTWriter.encode(.compound(entities))
        if fault == .noncanonicalEntity {
            let source = try XCTUnwrap(NBTListRecords.read(entityPayload, at: ["Entities"]))
            let fields = try SaveWorldFixture.fields(XCTUnwrap(entities["Entities"]?.items.last))
            var raw = Data()
            for name in ["Pos", "id"] { raw.append(try NBTWriter.encode(.compound([name: fields[name]!])).dropFirst(3).dropLast()) }
            raw.append(0)
            entityPayload = try source.replacing(with: [source.record(0), raw])
        }
        try AnvilWriter.write([SaveWorldFixture.first: entityPayload], to: base.world.appendingPathComponent("entities"))
        entityBytes = try Data(contentsOf: base.world.appendingPathComponent("entities/r.0.0.mca"))
    }

    func document() -> WorldDocument {
        let backing = backing
        return WorldDocument(world: base.world, persistence: backing) { try backing.source($0) }
    }

    func verifySaved(undo: Bool = false) throws {
        let reader = AnvilReader(world: base.world)
        XCTAssertEqual(
            try reader.read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1),
            undo ? BlockState(name: "minecraft:stone", properties: [:]) : SaveWorldFixture.glass, label)
        let payload = try AnvilReader.payload(XCTUnwrap(reader.source(SaveWorldFixture.first)))
        let records = try XCTUnwrap(NBTListRecords.read(payload, at: blockPath))
        XCTAssertEqual(try (0..<records.count).map { try records.record($0) }, blockRecords, label)
        XCTAssertEqual(try Data(contentsOf: base.world.appendingPathComponent("entities/r.0.0.mca")), entityBytes, label)
        var originalNeighbor = NBTReader(base.neighborPayload)
        guard case .compound(var expectedNeighbor) = try originalNeighbor.read(),
            case .list(let sectionType, let sections)? = expectedNeighbor["sections"]
        else { throw WorldError.invalid("Invalid neighbour fixture") }
        expectedNeighbor["isLightOn"] = .byte(0)
        expectedNeighbor["sections"] = .list(
            type: sectionType,
            try sections.map { section in
                guard case .compound(var fields) = section else { throw WorldError.invalid("Invalid neighbour section fixture") }
                fields["SkyLight"] = nil
                fields["BlockLight"] = nil
                return .compound(fields)
            })
        var actualNeighbor = NBTReader(try AnvilReader.payload(XCTUnwrap(reader.source(SaveWorldFixture.neighbor))))
        XCTAssertEqual(try actualNeighbor.read(), .compound(expectedNeighbor), label)
        XCTAssertEqual(try Data(contentsOf: base.profile), base.profileBytes, label)
        XCTAssertEqual(try base.root()["test:foreign"], SaveWorldFixture.typed, label)
    }

    func verifyOriginalRecords() throws {
        let source = try XCTUnwrap(backing.source(SaveWorldFixture.first))
        let restored = try QuarantineFixture(fault)
        defer { restored.remove() }
        let original = try XCTUnwrap(restored.backing.source(SaveWorldFixture.first))
        XCTAssertEqual(source.column.quarantined?.map(\.payload), original.column.quarantined?.map(\.payload), label)
        XCTAssertEqual(source.column.entities, original.column.entities, label)
        XCTAssertEqual(source.column.blockEntities, original.column.blockEntities, label)
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(AnvilReader(world: base.world).source(SaveWorldFixture.first))), terrainPayload, label)
        XCTAssertEqual(try Data(contentsOf: base.world.appendingPathComponent("poi/r.0.0.mca")), poiBytes, label)
        XCTAssertEqual(
            try AnvilReader.payload(XCTUnwrap(AnvilReader(world: base.world).source(SaveWorldFixture.neighbor))), base.neighborPayload, label)
        if fault == .mismatchedPosition {
            XCTAssertEqual(
                try AnvilReader.payload(XCTUnwrap(AnvilReader(world: base.world).source(SaveWorldFixture.first, folder: "entities"))),
                try XCTUnwrap(original.column.quarantined?.first).payload, label)
        }
    }

    func verifyRemoval(_ record: QuarantinedRecord) throws {
        let source = try XCTUnwrap(backing.source(SaveWorldFixture.first))
        XCTAssertEqual(source.column.sections[0]?.state(1, 1, 1).name, "minecraft:stone", label)
        XCTAssertFalse((source.column.quarantined ?? []).contains(where: { $0.id == record.id && $0.payload == record.payload }), label)
        if fault == .duplicateBlockEntity {
            XCTAssertEqual(source.column.blockEntities.count, 1, label)
            XCTAssertTrue(source.column.quarantined?.isEmpty != false, label)
        }
        if record.index == nil { XCTAssertNil(try AnvilReader(world: base.world).source(SaveWorldFixture.first, folder: "entities"), label) }
        let reader = AnvilReader(world: base.world)
        var nbt = NBTReader(terrainPayload)
        var before = try SaveWorldFixture.fields(nbt.read())
        var after = try SaveWorldFixture.fields(base.root())
        for key in ["block_entities", "TileEntities", "Entities"] {
            before[key] = nil
            after[key] = nil
        }
        XCTAssertEqual(after, before, label)
        XCTAssertEqual(try Data(contentsOf: base.world.appendingPathComponent("poi/r.0.0.mca")), poiBytes, label)
        if let payload = try reader.source(SaveWorldFixture.first, folder: record.folder),
            let list = try NBTListRecords.read(AnvilReader.payload(payload), at: record.path)
        {
            let values = try (0..<list.count).map { try list.record($0) }
            XCTAssertEqual(values.filter { $0 == record.payload }.count, fault == .duplicateBlockEntity ? 1 : 0, label)
        }
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(SaveWorldFixture.neighbor))), base.neighborPayload, label)
        XCTAssertEqual(try Data(contentsOf: base.profile), base.profileBytes, label)
    }

    func remove() { base.remove() }
}
