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
