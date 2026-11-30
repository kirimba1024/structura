import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class WorldVersionSafetyTests: XCTestCase {
    func testEntitySaveAndUndoPreserveAnOlderEntityHeaderAndForeignFields() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        var original = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
        original["DataVersion"] = .int(2860)
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(original))], to: fixture.world.appendingPathComponent("entities"))
        let document = fixture.document()
        try await fixture.edit(document)
        _ = try await document.save()
        let saved = try fixture.root(folder: "entities")
        XCTAssertEqual(saved["DataVersion"], .int(2860))
        XCTAssertEqual(saved["test:root"], SaveWorldFixture.typed)
        XCTAssertEqual(saved["Entities"]?.items.first?["test:entity"], SaveWorldFixture.typed)
        _ = try await document.travel(to: 0, id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try fixture.root(folder: "entities"), .compound(original))
    }

    func testSelectiveUndoKeepsTheEntityFileVersionForTheNextMoveAndSave() async throws {
        let address = SaveWorldFixture.first
        let source = BlockPosition(x: 5, y: 2, z: 5)
        let selection = BlockSelection(source, source)
        for (terrainVersion, entityVersion) in [(3955, 3700), (3700, 3955)] {
            let fixture = try SaveWorldFixture(version: terrainVersion)
            defer { fixture.remove() }
            let entityFolder = fixture.world.appendingPathComponent("entities")
            let entityFile = entityFolder.appendingPathComponent("r.0.0.mca")
            let terrainFile = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let terrainBefore = try Data(contentsOf: terrainFile)
            var stack = NBTCompound(["id": .string("minecraft:diamond"), "test:item": SaveWorldFixture.typed])
            if entityVersion == 3700 { stack["Count"] = .byte(64) } else { stack["count"] = .int(64) }
            let item: NBT = .compound([
                "id": .string("minecraft:item"), "UUID": .ints([10, 11, 12, 13]), "Age": .short(0), "Item": .compound(stack),
                "Pos": .list(type: 6, [.double(5.5), .double(2), .double(5.5)]),
            ])
            var initial = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
            initial["DataVersion"] = .int(Int32(entityVersion))
            initial["Entities"] = .list(type: 10, [fixture.parent, item])
            try AnvilWriter.write([address: NBTWriter.encode(.compound(initial))], to: entityFolder)
            let entityBytes = try Data(contentsOf: entityFile)
            let document = fixture.document()

            let editedItem = try NBTPath("Age").replacing(in: item, with: .short(20))
            let editedParent = try NBTPath("test:entity.short").replacing(in: fixture.parent, with: .short(301))
            func edit(_ before: NBT, _ after: NBT, selection: BlockSelection) async throws -> DocumentChange {
                let patch = EntityPatch(before: [before], after: [after], scoped: true, version: .known(entityVersion))
                return try await document.edit([RegionEdit(selection: selection, patchingEntities: patch)], label: "Edit entity", id: UUID())
            }
            let original = try await edit(item, editedItem, selection: selection)
            let command = try XCTUnwrap(original.commandID)
            let parentPosition = BlockPosition(x: 3, y: 2, z: 3)
            _ = try await edit(fixture.parent, editedParent, selection: BlockSelection(parentPosition, parentPosition))
            _ = try await document.undoOnly(command, revision: document.revision, id: UUID())

            func verifyColumn(_ loaded: ChunkColumn?, item expected: NBT) throws -> WorldEntity {
                let column = try XCTUnwrap(loaded)
                XCTAssertEqual(column.dataVersion, terrainVersion)
                XCTAssertEqual(column.entityVersion, .known(entityVersion))
                XCTAssertEqual(column.entities.map(\.version), Array(repeating: .known(entityVersion), count: 3))
                XCTAssertEqual(column.entities.first { $0.id == "minecraft:pig" }?.data, editedParent)
                let restored = try XCTUnwrap(column.entities.first { $0.id == "minecraft:item" })
                XCTAssertEqual(restored.data, expected)
                return restored
            }
            _ = try await verifyColumn(document.column(address), item: item)
            _ = try await document.undo(id: UUID())
            _ = try await verifyColumn(document.column(address), item: editedItem)
            _ = try await document.redo(id: UUID())
            let restored = try await verifyColumn(document.column(address), item: item)
            XCTAssertEqual(try Data(contentsOf: entityFile), entityBytes)

            func move(to x: Double) throws -> EntityTransformPlan {
                let moved = try NBTPath("Pos[0]").replacing(in: restored.data, with: .double(x))
                let entities = try WorldEntity.read(.list(type: 10, [moved]), dataVersion: entityVersion)
                return EntityTransformPlan(before: restored, after: try XCTUnwrap(entities.first), label: "Move item")
            }
            let crossVersion = try move(to: 17.5)
            let revision = await document.revision
            do {
                _ = try await document.edit(crossVersion.edits(), label: crossVersion.label, id: UUID())
                XCTFail("A cross-version Move was accepted after selective Undo")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("\(entityVersion) does not match destination \(terrainVersion)"))
            }
            let unchangedRevision = await document.revision
            XCTAssertEqual(unchangedRevision, revision)
            _ = try await verifyColumn(document.column(address), item: item)

            let local = try move(to: 6.5)
            _ = try await document.edit(local.edits(), label: local.label, id: UUID())
            _ = try await document.save()
            let saved = try fixture.root(folder: "entities")
            XCTAssertEqual(saved["DataVersion"], .int(Int32(entityVersion)))
            XCTAssertEqual(saved["test:root"], SaveWorldFixture.typed)
            XCTAssertEqual(saved["Entities"]?.items.first { $0["id"] == .string("minecraft:item") }, local.after.data)
            _ = try await verifyColumn(fixture.document().column(address), item: local.after.data)
            XCTAssertEqual(try Data(contentsOf: terrainFile), terrainBefore)
        }
    }

    func testMissingEntityFileUsesTheTerrainVersionOnlyWhenCreated() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try FileManager.default.removeItem(at: fixture.world.appendingPathComponent("entities"))
        let document = fixture.document()
        let selection = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        _ = try await document.edit(
            [
                RegionEdit(selection: selection, patchingEntities: EntityPatch(before: [], after: [fixture.parent], scoped: false, selected: false))
            ], label: "Add entity", id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try fixture.root(folder: "entities")["DataVersion"], .int(3955))
        XCTAssertEqual(try fixture.root(folder: "entities")["Entities"], .list(type: 10, [fixture.parent]))
    }

    func testUnknownOrNewerEntityHeadersRejectSaveBeforeAnyFileIsInstalled() async throws {
        for version: NBT? in [nil, .string("unknown"), .int(0), .int(5000)] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            var fields = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
            fields["DataVersion"] = version
            try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(fields))], to: fixture.world.appendingPathComponent("entities"))
            let paths = ["region/r.0.0.mca", "region/r.1.0.mca", "poi/r.0.0.mca", "entities/r.0.0.mca"]
            let before = try paths.map { try Data(contentsOf: fixture.world.appendingPathComponent($0)) }
            let document = fixture.document()
            try await fixture.edit(document)
            do {
                _ = try await document.save()
                XCTFail("Accepted unknown entity version \(String(describing: version))")
            } catch { XCTAssertTrue(error.localizedDescription.contains("DataVersion"), error.localizedDescription) }
            for (path, bytes) in zip(paths, before) { XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent(path)), bytes) }
            let status = await document.status()
            XCTAssertTrue(status.isDirty)
            XCTAssertTrue(status.canUndo)
            XCTAssertFalse(status.saving)
        }
    }

    func testOldWorldColumnCanBeReadAndCopiedButCannotEnterPreviewOrHistory() async throws {
        let fixture = try OldWorldFixture()
        defer { fixture.remove() }
        let document = fixture.document(persistent: true)
        fixture.verifyCopied(try await document.readSelection(fixture.selection))
        do {
            _ = try await document.prepareEdit([fixture.edit], label: "Fill")
            XCTFail("Preview accepted an old world chunk")
        } catch { XCTAssertTrue(error.localizedDescription.contains("2586"), error.localizedDescription) }
        do {
            _ = try await document.edit([fixture.edit], label: "Fill", id: UUID())
            XCTFail("Apply accepted an old world chunk")
        } catch { XCTAssertTrue(error.localizedDescription.contains("2586"), error.localizedDescription) }
        let status = await document.status()
        let history = await document.history()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(history.entries.count, 0)
        try fixture.verifyUnchanged()
    }

    func testTransientDocumentCanEditAnOldWorldColumnInMemory() async throws {
        let fixture = try OldWorldFixture()
        defer { fixture.remove() }
        let transient = fixture.document(persistent: false)
        let change = try await transient.edit([fixture.edit], label: "Transient edit", id: UUID())
        XCTAssertEqual(change.changedBlocks, 1)
        fixture.verifyChanged(try await transient.readSelection(fixture.selection))
        try fixture.verifyUnchanged()
    }
}

private final class OldWorldFixture: Sendable {
    let world: URL
    let region: URL
    let before: Data
    let backing: DocumentPersistence
    let selection = BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 1, y: 1, z: 1))
    var edit: RegionEdit { RegionEdit(selection: selection, state: SaveWorldFixture.glass) }

    init() throws {
        world = try makeTestWorld()
        let root: NBT = .compound([
            "DataVersion": .int(2586),
            "Level": .compound([
                "xPos": .int(0), "zPos": .int(0), "Status": .string("full"),
                "Sections": .list(type: 10, [.compound(["Y": .byte(0), "Palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])])])]),
            ]),
        ])
        try AnvilWriter.write([ColumnAddress(x: 0, z: 0): NBTWriter.encode(root)], to: world.appendingPathComponent("region"))
        region = world.appendingPathComponent("region/r.0.0.mca")
        before = try Data(contentsOf: region)
        backing = .world(world)
    }

    func document(persistent: Bool) -> WorldDocument {
        let backing = backing
        return WorldDocument(world: world, persistence: persistent ? backing : nil) { try backing.source($0) }
    }

    func verifyCopied(_ value: BlockClipboard) { XCTAssertEqual(value.state(.zero)?.name, "minecraft:stone") }
    func verifyChanged(_ value: BlockClipboard) { XCTAssertEqual(value.state(.zero), SaveWorldFixture.glass) }
    func verifyUnchanged() throws { XCTAssertEqual(try Data(contentsOf: region), before) }
    func remove() { try? FileManager.default.removeItem(at: world) }
}
