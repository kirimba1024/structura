import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class WorldSavePreservationTests: XCTestCase {
    func testInventoryOnlySaveUndoRedoPreservesTerrainLightHeightmapsTicksAndPOI() async throws {
        for version in [3465, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let before = try fixture.root()
            let point = BlockPosition(x: 2, y: 1, z: 2)
            let document = fixture.document()
            let selection = BlockSelection(point, point)
            let clipboard = try await document.copy(selection, id: UUID())
            let object = try XCTUnwrap(clipboard.objects.first)
            let updated = try InventoryEditing.update(object.data, slot: 0, item: "minecraft:diamond", count: 7, dataVersion: version)
            let value = BlockClipboard(
                dataVersion: version, size: clipboard.size, palette: clipboard.palette, indices: clipboard.indices,
                objects: [BlockEntity(position: object.position, data: updated)])
            _ = try await document.edit([RegionEdit(selection: selection, pasting: value)], label: "Inventory", id: UUID())
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try fixture.root()
                var expected = try SaveWorldFixture.fields(before)
                if step != 1 { expected["block_entities"] = .list(type: 10, [BlockEntity(position: object.position, data: updated).moved(to: point).data]) }
                XCTAssertEqual(saved, .compound(expected), "Inventory Save/Undo/Redo changed terrain NBT, step \(step), version \(version)")
                XCTAssertEqual(try fixture.root(folder: "poi"), fixture.poi)
                XCTAssertEqual(try fixture.root(SaveWorldFixture.second), fixture.original[SaveWorldFixture.second])
                XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.neighbor))), fixture.neighborPayload)
            }
        }
    }

    func testSaveUndoRedoPreservesBlockStateContainerAndUnchangedPaletteMetadata() async throws {
        for version in [3465, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            var root = try SaveWorldFixture.fields(fixture.root())
            var sections = try XCTUnwrap(root["sections"]?.items)
            var section = try SaveWorldFixture.fields(sections[0])
            var states = try SaveWorldFixture.fields(XCTUnwrap(section["block_states"]))
            let codec = NBT.long(9_007_199_254_740_993)
            let extra = NBT.list(type: 4, [])
            states["mod:codec"] = codec
            var palette = try XCTUnwrap(states["palette"]?.items)
            var stone = try SaveWorldFixture.fields(palette[0])
            stone["mod:palette"] = extra
            palette[0] = .compound(stone)
            states["palette"] = .list(type: 10, palette)
            section["block_states"] = .compound(states)
            sections[0] = .compound(section)
            root["sections"] = .list(type: 10, sections)
            try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(root))], to: fixture.world.appendingPathComponent("region"))
            let document = fixture.document()
            let point = SaveWorldFixture.point
            _ = try await document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
            for step in 0..<3 {
                if step == 1 { _ = try await document.undo(id: UUID()) }
                if step == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try fixture.root()
                let savedSections = try XCTUnwrap(saved["sections"]?.items)
                let container = try XCTUnwrap(savedSections.first { $0["Y"]?.integer == 0 }?["block_states"])
                XCTAssertEqual(container["mod:codec"], codec)
                XCTAssertEqual(container["palette"]?.items.first { $0["Name"]?.text == "minecraft:stone" }?["mod:palette"], extra)
                for key in ["block_states", "biomes", "test:section"] {
                    XCTAssertEqual(savedSections.first { $0["Y"]?.integer == 1 }?[key], sections.first { $0["Y"]?.integer == 1 }?[key])
                }
                XCTAssertEqual(try fixture.root(SaveWorldFixture.second), fixture.original[SaveWorldFixture.second])
                let reader = AnvilReader(world: fixture.world)
                XCTAssertEqual(try reader.read(point.column)?.sections[0]?.state(1, 1, 1).name, step == 1 ? "minecraft:stone" : "minecraft:glass")
                try assertRelightPreservesNeighbor(fixture)
            }
        }
    }

    func testAmbiguousPaletteMetadataRefusesSaveBeforeInstallingFiles() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        var root = try SaveWorldFixture.fields(fixture.root())
        var sections = try XCTUnwrap(root["sections"]?.items)
        var section = try SaveWorldFixture.fields(sections[0])
        var states = try SaveWorldFixture.fields(XCTUnwrap(section["block_states"]))
        var palette = try XCTUnwrap(states["palette"]?.items)
        var duplicate = try SaveWorldFixture.fields(palette[0])
        duplicate["mod:ambiguous"] = .long(7)
        palette.append(.compound(duplicate))
        states["palette"] = .list(type: 10, palette)
        section["block_states"] = .compound(states)
        sections[0] = .compound(section)
        root["sections"] = .list(type: 10, sections)
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(root))], to: fixture.world.appendingPathComponent("region"))
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let before = try Data(contentsOf: file)
        let document = fixture.document()
        let point = SaveWorldFixture.point
        _ = try await document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
        do {
            _ = try await document.save()
            XCTFail("Accepted ambiguous palette metadata")
        } catch { XCTAssertTrue(error.localizedDescription.contains("ambiguous"), error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: file), before)
        let files = await document.savedFiles
        let status = await document.status()
        XCTAssertTrue(files.isEmpty)
        XCTAssertTrue(status.isDirty)
    }

    func testWholeSectionReplaceSaveUndoRedoKeepsPackedCellsAndUntouchedNBT() async throws {
        for version in [3465, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let document = fixture.document()
            let reader = AnvilReader(world: fixture.world)
            let original = try XCTUnwrap(reader.read(SaveWorldFixture.first))
            let before = try XCTUnwrap(original.sections[0])
            let selection = BlockSelection(.zero, BlockPosition(x: 15, y: 15, z: 15))
            let result = try await document.edit(
                [
                    RegionEdit(
                        selection: selection, state: SaveWorldFixture.glass,
                        matching: .init(name: "minecraft:stone", properties: [:]))
                ], label: "Replace", id: UUID())
            XCTAssertEqual(result.changedBlocks, 4095)
            let edited = try await document.column(SaveWorldFixture.first)
            XCTAssertEqual(edited?.sections[0]?.indices, before.indices)
            _ = try await document.save()
            let saved = try XCTUnwrap(reader.read(SaveWorldFixture.first))
            let savedPage = try XCTUnwrap(saved.sections[0])
            for i in 0..<4096 {
                let old = before.palette[Int(before.indices[i])]
                XCTAssertEqual(savedPage.palette[Int(savedPage.indices[i])], old.name == "minecraft:stone" ? SaveWorldFixture.glass : old)
            }
            XCTAssertEqual(saved.blockEntities, original.blockEntities)
            XCTAssertEqual(saved.sections[1], original.sections[1])
            let root = try fixture.root()
            XCTAssertEqual(root["test:foreign"], SaveWorldFixture.typed)
            let section = try XCTUnwrap(root["sections"]?.items.first { $0["Y"]?.integer == 0 })
            let originalSection = fixture.original[SaveWorldFixture.first]?["sections"]?.items.first { $0["Y"]?.integer == 0 }
            XCTAssertEqual(section["test:section"], SaveWorldFixture.typed)
            XCTAssertEqual(section["biomes"], originalSection?["biomes"])
            try assertRelightPreservesNeighbor(fixture)
            XCTAssertEqual(try fixture.root(SaveWorldFixture.second), fixture.original[SaveWorldFixture.second])
            _ = try await document.undo(id: UUID())
            _ = try await document.save()
            XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections, original.sections)
            XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.blockEntities, original.blockEntities)
            _ = try await document.redo(id: UUID())
            _ = try await document.save()
            XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections, saved.sections)
            XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.blockEntities, original.blockEntities)
        }
    }

    func testOneBlockSavePreservesTypedForeignFieldsTicksBiomesAndNeighborData() async throws {
        for version in [3465, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let document = fixture.document()
            let point = SaveWorldFixture.point
            _ = try await document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
            _ = try await document.save()
            let saved = try fixture.root()
            XCTAssertTrue(
                try normalized(saved) == normalized(XCTUnwrap(fixture.original[SaveWorldFixture.first])), "Unexpected NBT difference, DataVersion \(version)")
            let reader = AnvilReader(world: fixture.world)
            let column = try XCTUnwrap(reader.read(SaveWorldFixture.first))
            XCTAssertEqual(column.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass)
            try assertRelightPreservesNeighbor(fixture)
            XCTAssertEqual(try fixture.root(SaveWorldFixture.second), fixture.original[SaveWorldFixture.second])
            XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
            XCTAssertEqual(saved["block_ticks"]?.items.count, 3)
            XCTAssertEqual(saved["fluid_ticks"]?.items.count, 3)
            XCTAssertEqual(try fixture.root(folder: "entities")["Entities"], .list(type: 10, [fixture.parent]))
            var expectedPOI = try SaveWorldFixture.fields(fixture.poi)
            var sections = try SaveWorldFixture.fields(XCTUnwrap(expectedPOI["Sections"]))
            var section = try SaveWorldFixture.fields(XCTUnwrap(sections["0"]))
            section["Valid"] = .byte(0)
            sections["0"] = .compound(section)
            expectedPOI["Sections"] = .compound(sections)
            XCTAssertEqual(try fixture.root(folder: "poi"), .compound(expectedPOI))
            _ = try await document.undo(id: UUID())
            _ = try await document.save()
            XCTAssertTrue(try normalized(fixture.root()) == normalized(XCTUnwrap(fixture.original[SaveWorldFixture.first])), "Undo changed protected NBT")
            XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        }
    }

    private func assertRelightPreservesNeighbor(_ fixture: SaveWorldFixture) throws {
        XCTAssertEqual(try fixture.root(SaveWorldFixture.neighbor), try fixture.relitNeighbor())
    }

    private func normalized(_ root: NBT) throws -> NBT {
        var fields = try SaveWorldFixture.fields(root)
        fields["Heightmaps"] = nil
        fields["isLightOn"] = nil
        fields["sections"] = .list(
            type: 10,
            try (fields["sections"]?.items ?? []).map { value in
                var section = try SaveWorldFixture.fields(value)
                if section["Y"]?.integer == 0 { section["block_states"] = nil }
                section["SkyLight"] = nil
                section["BlockLight"] = nil
                return .compound(section)
            })
        for name in ["block_ticks", "fluid_ticks"] {
            let ticks = fields[name]?.items.filter { $0["x"]?.integer != 1 || $0["y"]?.integer != 1 || $0["z"]?.integer != 1 } ?? []
            fields[name] = .list(type: 10, ticks)
        }
        return .compound(fields)
    }
}
