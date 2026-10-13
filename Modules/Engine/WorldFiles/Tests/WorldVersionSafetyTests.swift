import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class WorldVersionSafetyTests: XCTestCase {
    func testEntitySaveAndUndoPreserveAnOlderEntityHeaderAndForeignFields() async throws {
        let fixture = try SaveWorldFixture(); defer { fixture.remove() }
        var original = try SaveWorldFixture.fields(fixture.root(folder: "entities")); original["DataVersion"] = .int(2860)
        try AnvilWriter.write([SaveWorldFixture.first:NBTWriter.encode(.compound(original))],to: fixture.world.appendingPathComponent("entities"))
        let document = fixture.document()
        try await fixture.edit(document)
        _ = try await document.save()
        let saved = try fixture.root(folder: "entities")
        XCTAssertEqual(saved["DataVersion"],.int(2860))
        XCTAssertEqual(saved["test:root"],SaveWorldFixture.typed)
        XCTAssertEqual(saved["Entities"]?.items.first?["test:entity"],SaveWorldFixture.typed)
        _ = try await document.travel(to: 0,id: UUID()); _ = try await document.save()
        XCTAssertEqual(try fixture.root(folder: "entities"),.compound(original))
    }

    func testMissingEntityFileUsesTheTerrainVersionOnlyWhenCreated() async throws {
        let fixture = try SaveWorldFixture(); defer { fixture.remove() }
        try FileManager.default.removeItem(at: fixture.world.appendingPathComponent("entities"))
        let document = fixture.document(),selection = BlockSelection(.zero,.init(x: 15,y: 15,z: 15))
        _ = try await document.edit([RegionEdit(selection: selection,state: .air,changesBlocks: false,
            entityPatch: EntityPatch(before: [],after: [fixture.parent],scoped: false,selected: false))],label: "Add entity",id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try fixture.root(folder: "entities")["DataVersion"],.int(3955))
        XCTAssertEqual(try fixture.root(folder: "entities")["Entities"],.list(type: 10,[fixture.parent]))
    }

    func testUnknownOrNewerEntityHeadersRejectSaveBeforeAnyFileIsInstalled() async throws {
        for version: NBT? in [nil,.string("unknown"),.int(0),.int(5000)] {
            let fixture = try SaveWorldFixture(); defer { fixture.remove() }
            var fields = try SaveWorldFixture.fields(fixture.root(folder: "entities")); fields["DataVersion"] = version
            try AnvilWriter.write([SaveWorldFixture.first:NBTWriter.encode(.compound(fields))],to: fixture.world.appendingPathComponent("entities"))
            let paths = ["region/r.0.0.mca","region/r.1.0.mca","poi/r.0.0.mca","entities/r.0.0.mca"]
            let before = try paths.map { try Data(contentsOf: fixture.world.appendingPathComponent($0)) }
            let document = fixture.document(); try await fixture.edit(document)
            do { _ = try await document.save(); XCTFail("Accepted unknown entity version \(String(describing: version))") }
            catch { XCTAssertTrue(error.localizedDescription.contains("DataVersion"),error.localizedDescription) }
            for (path,bytes) in zip(paths,before) { XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent(path)),bytes) }
            let status = await document.status()
            XCTAssertTrue(status.isDirty); XCTAssertTrue(status.canUndo); XCTAssertFalse(status.saving)
        }
    }

    func testOldWorldColumnCanBeReadAndCopiedButCannotEnterPreviewOrHistory() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0,z: 0)
        let root: NBT = .compound(["DataVersion":.int(2586),"Level":.compound(["xPos":.int(0),"zPos":.int(0),"Status":.string("full"),
            "Sections":.list(type: 10,[.compound(["Y":.byte(0),"Palette":.list(type: 10,[.compound(["Name":.string("minecraft:stone")])])])])])])
        try AnvilWriter.write([address:NBTWriter.encode(root)],to: world.appendingPathComponent("region"))
        let region = world.appendingPathComponent("region/r.0.0.mca"),before = try Data(contentsOf: region)
        let backing = DocumentPersistence.world(world),document = WorldDocument(world: world,persistence: backing) { try backing.source($0) }
        let selection = BlockSelection(.init(x: 1,y: 1,z: 1),.init(x: 1,y: 1,z: 1))
        let copied = try await document.readSelection(selection)
        XCTAssertEqual(copied.state(.zero)?.name,"minecraft:stone")
        let edit = RegionEdit(selection: selection,state: SaveWorldFixture.glass)
        do { _ = try await document.prepareEdit([edit],label: "Fill"); XCTFail("Preview accepted an old world chunk") }
        catch { XCTAssertTrue(error.localizedDescription.contains("2586"),error.localizedDescription) }
        do { _ = try await document.edit([edit],label: "Fill",id: UUID()); XCTFail("Apply accepted an old world chunk") }
        catch { XCTAssertTrue(error.localizedDescription.contains("2586"),error.localizedDescription) }
        let status = await document.status(),history = await document.history()
        XCTAssertFalse(status.isDirty); XCTAssertFalse(status.canUndo); XCTAssertEqual(history.entries.count,0)
        XCTAssertEqual(try Data(contentsOf: region),before)
        try await verifyTransientEditing(world,selection: selection)
    }

    private func verifyTransientEditing(_ world: URL,selection: BlockSelection) async throws {
        let backing = DocumentPersistence.world(world),edit = RegionEdit(selection: selection,state: SaveWorldFixture.glass)
        let transient = WorldDocument(world: world) { try backing.source($0) }
        _ = try await transient.edit([edit],label: "Transient edit",id: UUID())
        let changed = try await transient.readSelection(selection)
        XCTAssertEqual(changed.state(.zero),SaveWorldFixture.glass)
    }
}
