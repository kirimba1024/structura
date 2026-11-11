import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class CircuitConnectionSaveTests: XCTestCase {
    private let point = BlockPosition(x: 511, y: 0, z: 3)
    private let support = ColumnAddress(x: 32, z: 0)
    private func fixture(version: Int, wire: Bool, partnerChanges: Bool) throws -> SaveWorldFixture {
        let fixture = try SaveWorldFixture(version: version)
        var primary = try SaveWorldFixture.fields(fixture.root(support))
        primary["xPos"] = .int(31)
        primary["block_entities"] = .list(type: 10, [])
        primary["sections"] = .list(
            type: 10,
            [
                .compound([
                    "Y": .byte(0), "block_states": AnvilWriter.blockStates(SectionPage(y: 0, palette: [.air], indices: [UInt16](repeating: 0, count: 4096))),
                    "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]), "test:section": SaveWorldFixture.typed,
                ])
            ])
        var neighbour = try SaveWorldFixture.fields(fixture.root(support))
        let column = try XCTUnwrap(AnvilReader(world: fixture.world).read(support))
        let old = try XCTUnwrap(column.sections[0])
        var palette = old.palette
        var indices = Array(old.indices)
        let east = point + BlockDirection.east.vector
        let values: [BlockPosition: BlockState]
        if wire {
            values = [
                east + BlockDirection.up.vector: try BlockCatalog.resolve(
                    partnerChanges ? "redstone_wire[power=11]" : "redstone_wire[power=11,east=side,west=side]")
            ]
        } else if partnerChanges {
            values = [
                east: try BlockCatalog.resolve("rail"), east + BlockDirection.east.vector: try BlockCatalog.resolve("rail"),
                east + BlockDirection.east.vector + BlockDirection.south.vector: try BlockCatalog.resolve("rail"),
            ]
        } else {
            values = [east + BlockDirection.up.vector: try BlockCatalog.resolve("rail[shape=east_west]")]
        }
        for (position, value) in values {
            palette.append(value)
            indices[position.index] = UInt16(palette.count - 1)
        }
        guard case .list(_, var sections) = neighbour["sections"] else { throw WorldError.invalid("Invalid test sections") }
        var section = try SaveWorldFixture.fields(sections[0])
        section["block_states"] = AnvilWriter.blockStates(SectionPage(y: 0, palette: palette, indices: indices))
        sections[0] = .compound(section)
        neighbour["sections"] = .list(type: 10, sections)
        try AnvilWriter.write(
            [point.column: NBTWriter.encode(.compound(primary)), support: NBTWriter.encode(.compound(neighbour))],
            to: fixture.world.appendingPathComponent("region"))
        return fixture
    }
    private func prepare(_ document: WorldDocument, wire: Bool, partnerChanges: Bool) async throws -> DocumentEditPreparation {
        let identifier = wire ? "redstone_wire[power=5]" : partnerChanges ? "rail[waterlogged=true]" : "powered_rail[powered=true,waterlogged=true]"
        let choice = try SurfacePlacement.choice(identifier)
        let edit = RegionEdit(selection: BlockSelection(point, point), state: choice.state, pattern: BlockPattern(entries: [choice], seed: 0), cells: [point])
        return try await document.prepareEdit(EditProposal.edit(edit, brush: true).validatedEdits(), label: "Circuit at region seam", context: [])
    }
    func testRailAndWireSaveReopenUndoRedoPreserveTypedForeignDataAcrossRegions() async throws {
        for version in [3700, 3837, 3955] {
            for wire in [false, true] {
                let fixture = try fixture(version: version, wire: wire, partnerChanges: true)
                defer { fixture.remove() }
                let originals = try [point.column: fixture.root(point.column), support: fixture.root(support)]
                let before = try XCTUnwrap(AnvilReader(world: fixture.world).read(support))
                let document = fixture.document()
                let prepared = try await prepare(document, wire: wire, partnerChanges: true)
                let east = point + BlockDirection.east.vector
                let affected = wire ? [point, east + BlockDirection.up.vector] : [point, east, east + BlockDirection.east.vector]
                let expected = try affected.map { position -> BlockState in
                    let column = try XCTUnwrap(prepared.after[position.column])
                    let page = try XCTUnwrap(column.sections[position.section])
                    return page.state(position.x & 15, position.y & 15, position.z & 15)
                }
                XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
                if !wire {
                    let third = affected[2]
                    XCTAssertEqual(expected[2], before.sections[third.section]?.state(third.x & 15, third.y & 15, third.z & 15) ?? .air)
                }
                _ = try await document.apply(prepared.edit, id: UUID())
                for phase in 0..<3 {
                    if phase == 1 { _ = try await document.undo(id: UUID()) }
                    if phase == 2 { _ = try await document.redo(id: UUID()) }
                    _ = try await document.save()
                    let states = affected.enumerated().map { index, position -> (BlockPosition, BlockState) in
                        let original =
                            position == point ? .air : before.sections[position.section]?.state(position.x & 15, position.y & 15, position.z & 15) ?? .air
                        return (position, phase == 1 ? original : expected[index])
                    }
                    for (position, state) in states {
                        let reopened = try XCTUnwrap(AnvilReader(world: fixture.world).read(position.column))
                        XCTAssertEqual(reopened.sections[position.section]?.state(position.x & 15, position.y & 15, position.z & 15) ?? .air, state)
                    }
                    try WorldEditNBTCheck.verify(fixture, states: states, version: version, columns: originals)
                }
            }
        }
    }
    func testCircuitSupportPreservesBlocksAndForeignDataDuringRelighting() async throws {
        for wire in [false, true] {
            let fixture = try fixture(version: 3955, wire: wire, partnerChanges: false)
            defer { fixture.remove() }
            let root = try fixture.root(support)
            let document = fixture.document()
            let prepared = try await prepare(document, wire: wire, partnerChanges: false)
            XCTAssertEqual(prepared.edit.command.columns, [point.column])
            _ = try await document.apply(prepared.edit, id: UUID())
            _ = try await document.save()
            XCTAssertEqual(try fixture.root(support), try fixture.relitNeighbor(root))
        }
    }
    func testCircuitSupportConflictSurvivesClearedHistory() async throws {
        for wire in [false, true] {
            let fixture = try fixture(version: 3955, wire: wire, partnerChanges: false)
            defer { fixture.remove() }
            let document = fixture.document()
            let prepared = try await prepare(document, wire: wire, partnerChanges: false)
            _ = try await document.apply(prepared.edit, id: UUID())
            let snapshot = await document.snapshot()
            _ = try await document.clearHistory(revision: snapshot.revision, id: UUID())
            let archive = await document.archive
            XCTAssertNotNil(archive.sources[support])
            var external = try SaveWorldFixture.fields(fixture.root(support))
            external["test:external"] = .short(19)
            try AnvilWriter.write([support: NBTWriter.encode(.compound(external))], to: fixture.world.appendingPathComponent("region"))
            let primaryFile = fixture.world.appendingPathComponent("region/r.0.0.mca")
            let primaryBytes = try Data(contentsOf: primaryFile)
            let supportFile = fixture.world.appendingPathComponent("region/r.1.0.mca")
            let changedSupport = try Data(contentsOf: supportFile)
            do {
                _ = try await document.save()
                XCTFail("Circuit shape was saved from stale support")
            } catch { XCTAssertTrue(error.localizedDescription.lowercased().contains("changed"), error.localizedDescription) }
            XCTAssertEqual(try Data(contentsOf: primaryFile), primaryBytes)
            XCTAssertEqual(try Data(contentsOf: supportFile), changedSupport)
        }
    }
}
