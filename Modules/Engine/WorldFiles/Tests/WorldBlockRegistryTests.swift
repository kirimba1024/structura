import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class WorldBlockRegistryTests: XCTestCase {
    func testInvalidCurrentPropertiesFailBeforePreviewApplyAndWriting() async throws {
        let invalid = [
            BlockState(name: "minecraft:oak_log", properties: ["axis": "diagonal"]),
            BlockState(name: "minecraft:stone", properties: ["axis": "x"]),
            BlockState(name: "minecraft:oak_stairs", properties: ["facing": "up"]),
        ]
        for version in [3700, 3837, 3955] {
            for state in invalid {
                let fixture = try SaveWorldFixture(version: version)
                defer { fixture.remove() }
                let document = fixture.document()
                let point = SaveWorldFixture.point
                let edit = RegionEdit(selection: BlockSelection(point, point), state: state)
                let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
                let before = try Data(contentsOf: file)
                do {
                    _ = try await document.prepareEdit([edit], label: "Fill")
                    XCTFail("Prepared invalid properties: " + state.identifier)
                } catch {
                    XCTAssertTrue(error.localizedDescription.contains("property"))
                    XCTAssertTrue(error.localizedDescription.contains(String(version)))
                }
                do {
                    _ = try await document.edit([edit], label: "Fill", id: UUID())
                    XCTFail("Applied invalid properties: " + state.identifier)
                } catch { XCTAssertTrue(error.localizedDescription.contains("export")) }
                let status = await document.status()
                XCTAssertEqual(status.revision, 0)
                XCTAssertFalse(status.canUndo)
                XCTAssertFalse(status.isDirty)
                XCTAssertEqual(try Data(contentsOf: file), before)
            }
        }
    }

    func testInvalidPropertyInALaterEditDoesNotAcceptEarlierChanges() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let point = SaveWorldFixture.point
        let distant = SaveWorldFixture.distant
        let edits = [
            RegionEdit(selection: BlockSelection(point, point), state: SaveWorldFixture.glass),
            RegionEdit(selection: BlockSelection(distant, distant), state: .init(name: "minecraft:oak_log", properties: ["axis": "diagonal"])),
        ]
        do {
            _ = try await document.edit(edits, label: "Fill", id: UUID())
            XCTFail("Accepted invalid properties in the second region")
        } catch { XCTAssertTrue(error.localizedDescription.contains("axis")) }
        let status = await document.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(status.isDirty)
        let column = try await document.column(SaveWorldFixture.first)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), .init(name: "minecraft:stone", properties: [:]))
        XCTAssertEqual(try fixture.root(), fixture.original[SaveWorldFixture.first])
        XCTAssertEqual(try fixture.root(SaveWorldFixture.second), fixture.original[SaveWorldFixture.second])
    }

    func testSameNamePropertyEditsKeepForeignFieldsAndCannotSpreadAnInvalidState() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let original = BlockState(name: "minecraft:oak_log", properties: ["axis": "y", "example:variant": "keep"])
        try store(original, in: fixture)
        let document = fixture.document()
        let point = SaveWorldFixture.point
        let selection = BlockSelection(point, point)
        let invalid = BlockState(name: original.name, properties: ["axis": "diagonal", "example:variant": "keep"])
        do {
            _ = try await document.fill(selection, with: invalid, id: UUID())
            XCTFail("Accepted an invalid change of the same block")
        } catch { XCTAssertTrue(error.localizedDescription.contains("axis=diagonal")) }
        let changed = BlockState(name: original.name, properties: ["axis": "x", "example:variant": "keep"])
        _ = try await document.fill(selection, with: changed, id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), changed)
        XCTAssertEqual(try fixture.root()["test:foreign"], SaveWorldFixture.typed)
        XCTAssertEqual(try fixture.root(SaveWorldFixture.second), fixture.original[SaveWorldFixture.second])
        let neighbor = BlockPosition(x: 2, y: 1, z: 1)
        do {
            _ = try await document.fill(BlockSelection(neighbor, neighbor), with: changed, id: UUID())
            XCTFail("Copied a foreign property into a new cell")
        } catch { XCTAssertTrue(error.localizedDescription.contains("example:variant")) }
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), original)
    }

    func testHistoricalWaterloggingAndTransientStatesKeepTheirExistingWritePolicy() async throws {
        let fixture = try SaveWorldFixture(version: 3465)
        defer { fixture.remove() }
        let document = fixture.document()
        let point = SaveWorldFixture.point
        let stairs = try BlockCatalog.resolve("minecraft:oak_stairs[waterlogged=true]")
        _ = try await document.fill(BlockSelection(point, point), with: stairs, id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), stairs)
        let column = try XCTUnwrap(AnvilReader(world: fixture.world).read(SaveWorldFixture.first))
        let invalid = BlockState(name: "minecraft:oak_log", properties: ["axis": "diagonal"])
        let changes = try BlockFill.changes(in: column, edit: RegionEdit(selection: BlockSelection(point, point), state: invalid))
        XCTAssertEqual(try XCTUnwrap(changes.first).page.state(1, 1, 1), invalid)
    }

    private func store(_ state: BlockState, in fixture: SaveWorldFixture) throws {
        let column = try XCTUnwrap(AnvilReader(world: fixture.world).read(SaveWorldFixture.first))
        let page = try XCTUnwrap(column.sections[0])
        let point = SaveWorldFixture.point
        var palette = page.palette
        var indices = Array(page.indices)
        indices[point.index] = UInt16(palette.count)
        palette.append(state)
        var fields = try SaveWorldFixture.fields(fixture.root())
        var sections = fields["sections"]!.items
        var section = try SaveWorldFixture.fields(sections[0])
        section["block_states"] = AnvilWriter.blockStates(SectionPage(y: 0, palette: palette, indices: indices))
        sections[0] = .compound(section)
        fields["sections"] = .list(type: 10, sections)
        try AnvilWriter.write([SaveWorldFixture.first: try NBTWriter.encode(.compound(fields))], to: fixture.world.appendingPathComponent("region"))
    }

    func testFutureCatalogBlocksFailBeforePreviewApplyOrWritingAnOlderWorld() async throws {
        for name in ["minecraft:crafter", "minecraft:trial_spawner", "minecraft:heavy_core"] {
            let fixture = try SaveWorldFixture(version: 3465)
            defer { fixture.remove() }
            let document = fixture.document()
            let state = try BlockCatalog.resolve(name)
            let point = SaveWorldFixture.point
            let edit = RegionEdit(selection: BlockSelection(point, point), state: state)
            let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let before = try Data(contentsOf: file)
            do {
                _ = try await document.prepareEdit([edit], label: "Fill")
                XCTFail("Prepared a future block")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(name))
                XCTAssertTrue(error.localizedDescription.contains("3465"))
            }
            do {
                _ = try await document.edit([edit], label: "Fill", id: UUID())
                XCTFail("Applied a future block")
            } catch { XCTAssertTrue(error.localizedDescription.contains("export")) }
            let status = await document.status()
            XCTAssertEqual(status.revision, 0)
            XCTAssertFalse(status.canUndo)
            XCTAssertFalse(status.isDirty)
            XCTAssertEqual(try Data(contentsOf: file), before)
            let column = try await document.column(SaveWorldFixture.first)
            XCTAssertEqual(column?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        }
    }

    func testSupportedAndModBlocksRetainTheChunkVersionAndForeignDataAcrossSave() async throws {
        for name in ["minecraft:glass", "example:machine"] {
            let fixture = try SaveWorldFixture(version: 3465)
            defer { fixture.remove() }
            let document = fixture.document()
            let point = SaveWorldFixture.point
            let state = BlockState(name: name, properties: name.hasPrefix("example:") ? ["mode": "foreign"] : [:])
            _ = try await document.fill(BlockSelection(point, point), with: state, id: UUID())
            _ = try await document.save()
            XCTAssertEqual(try fixture.root()["DataVersion"], .int(3465))
            XCTAssertEqual(try fixture.root()["test:root"], fixture.original[SaveWorldFixture.first]?["test:root"])
            XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), state)
            XCTAssertEqual(try fixture.root(SaveWorldFixture.second), fixture.original[SaveWorldFixture.second])
            _ = try await document.undo(id: UUID())
            _ = try await document.save()
            XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        }
    }

    func testAnUnsupportedNameAlreadyInThePaletteCannotBeCopiedIntoAnotherCell() throws {
        let state = BlockState(name: "minecraft:heavy_core", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        let page = SectionPage(y: 0, palette: [.air, state], indices: indices)
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3465, sections: [0: page], sourceBytes: 0, fingerprint: 0)
        let registry = try JavaBlockRegistry.schema(dataVersion: column.dataVersion)
        let point = BlockPosition(x: 1, y: 0, z: 0)
        XCTAssertThrowsError(
            try BlockFill.changes(in: column, edit: RegionEdit(selection: BlockSelection(point, point), state: state), blockRegistry: registry))
        let changed = try XCTUnwrap(
            BlockFill.changes(
                in: column, edit: RegionEdit(selection: BlockSelection(point, point), state: .init(name: "minecraft:stone", properties: [:])),
                blockRegistry: registry
            ).first)
        XCTAssertEqual(changed.page.state(0, 0, 0), state)
        XCTAssertEqual(changed.changedCells, [1])
    }

    func testCurrentWorldAllowsCurrentNamesAndMixedVersionEditIsAtomic() async throws {
        let fixture = try SaveWorldFixture(version: 3955)
        defer { fixture.remove() }
        let document = fixture.document()
        let point = SaveWorldFixture.point
        let state = try BlockCatalog.resolve("minecraft:heavy_core")
        _ = try await document.fill(BlockSelection(point, point), with: state, id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: fixture.world).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), state)
        let old = try SaveWorldFixture(version: 3465)
        defer { old.remove() }
        var second = try SaveWorldFixture.fields(old.root(SaveWorldFixture.second))
        second["DataVersion"] = .int(3955)
        try AnvilWriter.write([SaveWorldFixture.second: NBTWriter.encode(.compound(second))], to: old.world.appendingPathComponent("region"))
        let mixed = old.document()
        let selection = BlockSelection(.init(x: 15, y: 1, z: 1), .init(x: 16, y: 1, z: 1))
        do {
            _ = try await mixed.fill(selection, with: state, id: UUID())
            XCTFail("Accepted a mixed-version future block")
        } catch { XCTAssertTrue(error.localizedDescription.contains("3465")) }
        let status = await mixed.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.isDirty)
    }
}
