import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class WorldSavePreservationTests: XCTestCase {
    func testWholeSectionReplaceSaveUndoRedoKeepsPackedCellsAndUntouchedNBT() async throws {
        for version in [3465,3955] {
            let fixture = try SaveWorldFixture(version: version); defer { fixture.remove() }
            let document = fixture.document(),reader = AnvilReader(world: fixture.world)
            let original = try XCTUnwrap(reader.read(SaveWorldFixture.first))
            let before = try XCTUnwrap(original.sections[0])
            let selection = BlockSelection(.zero,BlockPosition(x: 15,y: 15,z: 15))
            let result = try await document.edit([RegionEdit(selection: selection,state: SaveWorldFixture.glass,
                matching: .init(name: "minecraft:stone",properties: [:]))],label: "Replace",id: UUID())
            XCTAssertEqual(result.changedBlocks,4095)
            let edited = try await document.column(SaveWorldFixture.first)
            XCTAssertEqual(edited?.sections[0]?.indices,before.indices)
            _ = try await document.save()
            let saved = try XCTUnwrap(reader.read(SaveWorldFixture.first)),savedPage = try XCTUnwrap(saved.sections[0])
            for i in 0..<4096 {
                let old = before.palette[Int(before.indices[i])]
                XCTAssertEqual(savedPage.palette[Int(savedPage.indices[i])],old.name == "minecraft:stone" ? SaveWorldFixture.glass : old)
            }
            XCTAssertEqual(saved.blockEntities,original.blockEntities)
            XCTAssertEqual(saved.sections[1],original.sections[1])
            let root = try fixture.root()
            XCTAssertEqual(root["test:foreign"],SaveWorldFixture.typed)
            let section = try XCTUnwrap(root["sections"]?.items.first { $0["Y"]?.integer == 0 })
            let originalSection = fixture.original[SaveWorldFixture.first]?["sections"]?.items.first { $0["Y"]?.integer == 0 }
            XCTAssertEqual(section["test:section"],SaveWorldFixture.typed)
            XCTAssertEqual(section["biomes"],originalSection?["biomes"])
            XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(SaveWorldFixture.neighbor))),fixture.neighborPayload)
            XCTAssertEqual(try fixture.root(SaveWorldFixture.second),fixture.original[SaveWorldFixture.second])
            _ = try await document.undo(id: UUID()); _ = try await document.save()
            XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections,original.sections)
            XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.blockEntities,original.blockEntities)
            _ = try await document.redo(id: UUID()); _ = try await document.save()
            XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections,saved.sections)
            XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.blockEntities,original.blockEntities)
        }
    }

    func testOneBlockSavePreservesTypedForeignFieldsTicksBiomesAndNeighborPayload() async throws {
        for version in [3465,3955] {
            let fixture = try SaveWorldFixture(version: version); defer { fixture.remove() }
            let document = fixture.document(),point = SaveWorldFixture.point
            _ = try await document.fill(BlockSelection(point,point),with: SaveWorldFixture.glass,id: UUID())
            _ = try await document.save()
            let saved = try fixture.root()
            XCTAssertTrue(try normalized(saved) == normalized(XCTUnwrap(fixture.original[SaveWorldFixture.first])),"Unexpected NBT difference, DataVersion \(version)")
            let reader = AnvilReader(world: fixture.world),column = try XCTUnwrap(reader.read(SaveWorldFixture.first))
            XCTAssertEqual(column.sections[0]?.state(1,1,1),SaveWorldFixture.glass)
            XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(SaveWorldFixture.neighbor))),fixture.neighborPayload)
            XCTAssertEqual(try fixture.root(SaveWorldFixture.second),fixture.original[SaveWorldFixture.second])
            XCTAssertEqual(try Data(contentsOf: fixture.profile),fixture.profileBytes)
            XCTAssertEqual(saved["block_ticks"]?.items.count,3)
            XCTAssertEqual(saved["fluid_ticks"]?.items.count,3)
            XCTAssertEqual(try fixture.root(folder: "entities")["Entities"],.list(type: 10,[fixture.parent]))
            var expectedPOI = try SaveWorldFixture.fields(fixture.poi)
            var sections = try SaveWorldFixture.fields(XCTUnwrap(expectedPOI["Sections"]))
            var section = try SaveWorldFixture.fields(XCTUnwrap(sections["0"])); section["Valid"] = .byte(0)
            sections["0"] = .compound(section); expectedPOI["Sections"] = .compound(sections)
            XCTAssertEqual(try fixture.root(folder: "poi"),.compound(expectedPOI))
            _ = try await document.undo(id: UUID()); _ = try await document.save()
            XCTAssertTrue(try normalized(fixture.root()) == normalized(XCTUnwrap(fixture.original[SaveWorldFixture.first])),"Undo changed protected NBT")
            XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections[0]?.state(1,1,1).name,"minecraft:stone")
        }
    }

    private func normalized(_ root: NBT) throws -> NBT {
        var fields = try SaveWorldFixture.fields(root)
        fields["Heightmaps"] = nil; fields["isLightOn"] = nil
        fields["sections"] = .list(type: 10,try (fields["sections"]?.items ?? []).map { value in
            var section = try SaveWorldFixture.fields(value)
            if section["Y"]?.integer == 0 { section["block_states"] = nil }
            section["SkyLight"] = nil; section["BlockLight"] = nil
            return .compound(section)
        })
        for name in ["block_ticks","fluid_ticks"] {
            let ticks = fields[name]?.items.filter { $0["x"]?.integer != 1 || $0["y"]?.integer != 1 || $0["z"]?.integer != 1 } ?? []
            fields[name] = .list(type: 10,ticks)
        }
        return .compound(fields)
    }
}
