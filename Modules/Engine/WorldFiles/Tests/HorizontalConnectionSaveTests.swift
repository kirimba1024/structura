import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class HorizontalConnectionSaveTests: XCTestCase {
    private let point = BlockPosition(x: 511, y: 0, z: 3)
    private let support = ColumnAddress(x: 32, z: 0)

    private func fixture() throws -> SaveWorldFixture {
        let fixture = try SaveWorldFixture()
        let page = SectionPage(y: 0, palette: [.air], indices: [UInt16](repeating: 0, count: 4096))
        let root: NBT = .compound([
            "DataVersion": .int(3955), "Status": .string("minecraft:full"), "xPos": .int(31), "zPos": .int(0),
            "yPos": .int(-4), "test:foreign": SaveWorldFixture.typed,
            "sections": .list(
                type: 10,
                [
                    .compound([
                        "Y": .byte(0), "block_states": AnvilWriter.blockStates(page),
                        "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
                        "test:section": SaveWorldFixture.typed,
                    ])
                ]), "block_entities": .list(type: 10, []),
        ])
        try AnvilWriter.write([point.column: try NBTWriter.encode(root)], to: fixture.world.appendingPathComponent("region"))
        return fixture
    }

    private func paint(_ document: WorldDocument, identifier: String) async throws -> PreparedDocumentEdit {
        let choice = try SurfacePlacement.choice(identifier)
        let edit = RegionEdit(
            selection: BlockSelection(point, point), state: choice.state,
            pattern: BlockPattern(entries: [choice], seed: 0), cells: [point])
        let prepared = try await document.prepareEdit(
            EditProposal.edit(edit, brush: true).validatedEdits(),
            label: "Connected block at region seam", context: [point.column, support])
        XCTAssertEqual(prepared.edit.command.columns, [point.column])
        XCTAssertEqual(prepared.after[point.column]?.sections[0]?.state(15, 0, 3).properties["east"], identifier.hasSuffix("_wall") ? "low" : "true")
        XCTAssertNotNil(prepared.edit.sources[support])
        return prepared.edit
    }

    func testNeighbourSideFixSurvivesSaveReopenUndoRedoAndIndependentNBT() async throws {
        for identifier in ["oak_fence", "glass_pane", "iron_bars", "cobblestone_wall"] {
            let fixture = try fixture()
            defer { fixture.remove() }
            let original = try BlockCatalog.resolve(identifier + (identifier.hasSuffix("_wall") ? "[east=low,north=none,south=none,west=none,waterlogged=true]" : "[east=true,north=false,south=false,west=false,waterlogged=true]"))
            let stone = try BlockCatalog.resolve("stone"), north = point + SIMD3(0, 0, -1), target = point + SIMD3(1, 0, 0)
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[point.index] = 1; indices[north.index] = 2
            let page = SectionPage(y: 0, palette: [.air, original, stone], indices: indices)
            var root = try SaveWorldFixture.fields(fixture.root(point.column))
            var section = try SaveWorldFixture.fields(try XCTUnwrap(root["sections"]?.items.first))
            section["block_states"] = AnvilWriter.blockStates(page)
            root["sections"] = .list(type: 10, [.compound(section)])
            try AnvilWriter.write([point.column: NBTWriter.encode(.compound(root))], to: fixture.world.appendingPathComponent("region"))
            let columns = try [point.column: fixture.root(point.column), support: fixture.root(support)]
            let document = fixture.document()
            let edit = RegionEdit(selection: BlockSelection(target, target), state: .air, cells: [target])
            let prepared = try await document.prepareEdit(EditProposal.edit(edit, brush: true).validatedEdits(), label: "Erase one neighbour", context: [point.column, support])
            XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
            _ = try await document.apply(prepared.edit, id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                var expected = original.properties
                expected["east"] = identifier.hasSuffix("_wall") ? (phase == 1 ? "low" : "none") : (phase == 1 ? "true" : "false")
                let state = BlockState(name: original.name, properties: expected)
                let saved = try XCTUnwrap(AnvilReader(world: fixture.world).read(point.column))
                XCTAssertEqual(saved.sections[0]?.state(15, 0, 3), state)
                XCTAssertEqual(try fixture.root(point.column)["test:foreign"], SaveWorldFixture.typed)
                try WorldEditNBTCheck.verify(fixture, states: [(point, state), (north, stone), (target, phase == 1 ? stone : .air)], version: 3955, columns: columns)
            }
        }
    }

    func testReadOnlySupportSurvivesApplyOtherEditsAndClearedHistoryAndRefusesStaleSave() async throws {
        for identifier in ["oak_fence", "glass_pane", "iron_bars", "cobblestone_wall"] {
            let fixture = try fixture()
            defer { fixture.remove() }
            let document = fixture.document()
            let region = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let prepared = try await paint(document, identifier: identifier)
            _ = try await document.apply(prepared, id: UUID())
            var archive = await document.archive
            XCTAssertNotNil(archive.sources[support])
            let decoded = try JSONDecoder().decode(DocumentCommand.self, from: JSONEncoder().encode(archive.commands[0]))
            XCTAssertTrue(decoded.pages[0].after.sourceDependencies?.contains(support) == true)
            let unrelated = BlockPosition(x: 1, y: 3, z: 1)
            _ = try await document.fill(BlockSelection(unrelated, unrelated), with: SaveWorldFixture.glass, id: UUID())
            archive = await document.archive
            XCTAssertNotNil(archive.sources[support])
            let snapshot = await document.snapshot()
            _ = try await document.clearHistory(revision: snapshot.revision, id: UUID())
            let next = unrelated + SIMD3(1, 0, 0)
            _ = try await document.fill(BlockSelection(next, next), with: SaveWorldFixture.glass, id: UUID())
            archive = await document.archive
            XCTAssertNotNil(archive.sources[support])
            let untouched = try Data(contentsOf: region)
            var external = try SaveWorldFixture.fields(fixture.root(support))
            external["test:external"] = .short(17)
            let air = SectionPage(y: 0, palette: [.air], indices: [UInt16](repeating: 0, count: 4096))
            let sections = try XCTUnwrap(external["sections"]?.items)
            external["sections"] = .list(
                type: 10,
                try sections.map { section in
                    var fields = try SaveWorldFixture.fields(section)
                    if fields["Y"]?.integer == 0 { fields["block_states"] = AnvilWriter.blockStates(air) }
                    return .compound(fields)
                })
            external["block_entities"] = .list(type: 10, [])
            try AnvilWriter.write([support: try NBTWriter.encode(.compound(external))], to: fixture.world.appendingPathComponent("region"))
            let externalFile = fixture.world.appendingPathComponent("region/r.1.0.mca")
            let externalBytes = try Data(contentsOf: externalFile)
            do {
                _ = try await document.save()
                XCTFail("Saved block connections computed from a support changed after Apply")
            } catch { XCTAssertTrue(error.localizedDescription.lowercased().contains("changed"), error.localizedDescription) }
            XCTAssertEqual(try Data(contentsOf: region), untouched)
            XCTAssertEqual(try Data(contentsOf: externalFile), externalBytes)
            let status = await document.status()
            XCTAssertTrue(status.isDirty)
        }
    }

    func testSaveAndUndoWriteConnectionsWithoutRewritingReadOnlySupport() async throws {
        for identifier in ["oak_fence", "glass_pane", "iron_bars", "cobblestone_wall"] {
            let fixture = try fixture()
            defer { fixture.remove() }
            let document = fixture.document()
            let externalFile = fixture.world.appendingPathComponent("region/r.1.0.mca")
            let original = try Data(contentsOf: externalFile)
            let columns = try [point.column: fixture.root(point.column), support: fixture.root(support)]
            let prepared = try await paint(document, identifier: identifier)
            _ = try await document.apply(prepared, id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try XCTUnwrap(AnvilReader(world: fixture.world).read(point.column))
                let state = saved.sections[0]?.state(15, 0, 3) ?? .air
                if phase == 1 {
                    XCTAssertEqual(state, .air)
                } else {
                    XCTAssertEqual(state.name, "minecraft:" + identifier)
                    XCTAssertEqual(state.properties["east"], identifier.hasSuffix("_wall") ? "low" : "true")
                }
                XCTAssertEqual(try fixture.root(point.column)["test:foreign"], SaveWorldFixture.typed)
                XCTAssertEqual(try Data(contentsOf: externalFile), original)
                let expected = phase == 1 ? BlockState.air : try BlockCatalog.resolve(identifier + (identifier.hasSuffix("_wall") ? "[east=low]" : "[east=true]"))
                try WorldEditNBTCheck.verify(fixture, states: [(point, expected)], version: 3955, columns: columns)
            }
        }
    }
}
