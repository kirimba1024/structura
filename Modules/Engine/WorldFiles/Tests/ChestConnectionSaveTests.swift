import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document

final class ChestConnectionSaveTests: XCTestCase {
    private let point = BlockPosition(x: 511, y: 0, z: 3)
    private var partner: BlockPosition { point + SIMD3(1, 0, 0) }

    private func fixture(version: Int, paired: Bool = false) throws -> SaveWorldFixture {
        let fixture = try SaveWorldFixture(version: version)
        var first = try SaveWorldFixture.fields(fixture.root(SaveWorldFixture.second))
        first["xPos"] = .int(31)
        first["block_entities"] = .list(type: 10, [])
        var firstIndices = [UInt16](repeating: 0, count: 4096)
        if paired {
            firstIndices[point.index] = 1
            first["block_entities"] = .list(
                type: 10,
                [
                    .compound([
                        "id": .string("minecraft:chest"), "x": .int(511), "y": .int(0), "z": .int(3),
                        "Items": .list(
                            type: 10,
                            [.compound(["Slot": .byte(4), "id": .string("minecraft:emerald"), "Count": .byte(2), "test:item": SaveWorldFixture.typed])]),
                        "test:container": SaveWorldFixture.typed,
                    ])
                ])
        }
        first["sections"] = .list(
            type: 10,
            [
                .compound([
                    "Y": .byte(0),
                    "block_states": AnvilWriter.blockStates(
                        SectionPage(y: 0, palette: paired ? [.air, try BlockCatalog.resolve("chest[facing=north,type=left]")] : [.air], indices: firstIndices)),
                    "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]), "test:section": SaveWorldFixture.typed,
                ])
            ])
        var second = try SaveWorldFixture.fields(fixture.root(SaveWorldFixture.second))
        let column = try XCTUnwrap(AnvilReader(world: fixture.world).read(partner.column))
        let page = try XCTUnwrap(column.sections[0])
        var palette = page.palette
        var indices = Array(page.indices)
        palette.append(try BlockCatalog.resolve("chest[facing=north,type=\(paired ? "right" : "single")]"))
        indices[partner.index] = UInt16(palette.count - 1)
        var sections = try second["sections"]!.compounds("sections")
        var section = try SaveWorldFixture.fields(sections[0])
        section["block_states"] = AnvilWriter.blockStates(SectionPage(y: 0, palette: palette, indices: indices))
        sections[0] = .compound(section)
        second["sections"] = .list(type: 10, sections)
        var objects = try second["block_entities"]!.compounds("block_entities")
        objects.append(
            .compound([
                "id": .string("minecraft:chest"), "x": .int(512), "y": .int(0), "z": .int(3),
                "Items": .list(
                    type: 10, [.compound(["Slot": .byte(26), "id": .string("minecraft:diamond"), "Count": .byte(7), "test:item": SaveWorldFixture.typed])]),
                "test:container": SaveWorldFixture.typed,
            ]))
        second["block_entities"] = .list(type: 10, objects)
        try AnvilWriter.write(
            [point.column: NBTWriter.encode(.compound(first)), partner.column: NBTWriter.encode(.compound(second))],
            to: fixture.world.appendingPathComponent("region"))
        return fixture
    }
    private func prepare(_ document: WorldDocument, identifier: String) async throws -> DocumentEditPreparation {
        let choice = try identifier == "air" ? BlockPattern.Entry(state: .air, weight: 1, retainsWater: true) : SurfacePlacement.choice(identifier)
        let edit = RegionEdit(selection: BlockSelection(point, point), state: choice.state, pattern: BlockPattern(entries: [choice], seed: 0), cells: [point])
        return try await document.prepareEdit(EditProposal.edit(edit, brush: true).validatedEdits(), label: "Chest at region seam", context: [])
    }

    func testPairEraseUndoRedoSaveReopenKeepBothTypedContainersAtRegionSeam() async throws {
        for version in [3700, 3837, 3955] {
            let fixture = try fixture(version: version)
            defer { fixture.remove() }
            let original = try [point.column: fixture.root(point.column), partner.column: fixture.root(partner.column)]
            let document = fixture.document()
            let joined = try await prepare(document, identifier: "chest[facing=north]")
            let existing = try XCTUnwrap(original[partner.column]?["block_entities"])
            var new = try SaveWorldFixture.fields(XCTUnwrap(JavaBlockEntityDefaults.data(for: BlockCatalog.resolve("chest"), dataVersion: version)))
            new["x"] = .int(511)
            new["y"] = .int(0)
            new["z"] = .int(3)
            _ = try await document.apply(joined.edit, id: UUID())
            for phase in 0..<5 {
                if phase == 1 || phase == 4 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                if phase == 3 {
                    let erased = try await prepare(document, identifier: "air")
                    _ = try await document.apply(erased.edit, id: UUID())
                }
                _ = try await document.save()
                let pair = phase == 0 || phase == 2 || phase == 4
                let states: [(BlockPosition, BlockState)] = [
                    (point, pair ? try BlockCatalog.resolve("chest[facing=north,type=left]") : .air),
                    (partner, try BlockCatalog.resolve("chest[facing=north,type=\(pair ? "right" : "single")]")),
                ]
                var expected = original
                var fields = try SaveWorldFixture.fields(expected[point.column]!)
                fields["block_entities"] = .list(type: 10, pair ? [.compound(new)] : [])
                expected[point.column] = .compound(fields)
                try WorldEditNBTCheck.verify(fixture, states: states, version: version, columns: expected)
                let reopened = try fixture.root(partner.column)
                XCTAssertEqual(reopened["block_entities"], existing)
                XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
            }
        }
    }

    func testExplicitSinglePreservesNeighbourDataDuringRelighting() async throws {
        let fixture = try fixture(version: 3955)
        defer { fixture.remove() }
        let root = try fixture.root(partner.column)
        let document = fixture.document()
        let prepared = try await prepare(document, identifier: "chest[facing=north,type=single]")
        XCTAssertEqual(prepared.edit.command.columns, [point.column])
        _ = try await document.apply(prepared.edit, id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try fixture.root(partner.column), try fixture.relitNeighbor(root))
    }

    func testRepaintTurnUndoRedoSaveAndFreshOpenPreserveBothTypedInventoriesAtRegionSeam() async throws {
        for version in [3700, 3837, 3955] {
            let fixture = try fixture(version: version, paired: true)
            defer { fixture.remove() }
            let original = try [point.column: fixture.root(point.column), partner.column: fixture.root(partner.column)]
            let document = fixture.document()
            let repeated = try await prepare(document, identifier: "chest[facing=north]")
            _ = try await document.apply(repeated.edit, id: UUID())
            _ = try await document.save()
            let northPair = [
                (point, try BlockCatalog.resolve("chest[facing=north,type=left]")), (partner, try BlockCatalog.resolve("chest[facing=north,type=right]")),
            ]
            try WorldEditNBTCheck.verify(fixture, states: northPair, version: version, columns: original)
            let turned = try await prepare(document, identifier: "chest[facing=south]")
            XCTAssertEqual(turned.edit.command.changedBlocks, 2)
            _ = try await document.apply(turned.edit, id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let states =
                    phase == 1
                    ? northPair
                    : [
                        (point, try BlockCatalog.resolve("chest[facing=south,type=single]")),
                        (partner, try BlockCatalog.resolve("chest[facing=north,type=single]")),
                    ]
                try WorldEditNBTCheck.verify(fixture, states: states, version: version, columns: original)
                let reopened = fixture.document()
                for (position, state) in states {
                    let column = try await reopened.column(position.column)
                    XCTAssertEqual(column?.sections[position.section]?.state(position.x & 15, position.y & 15, position.z & 15), state)
                    XCTAssertEqual(try fixture.root(position.column)["block_entities"], original[position.column]?["block_entities"])
                }
                XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
            }
        }
    }
}
