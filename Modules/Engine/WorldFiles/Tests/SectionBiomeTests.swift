import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class SectionBiomeTests: XCTestCase {
    func testNewSectionPreservesTheNearestSavedBiomePayloadAndLowerTie() throws {
        let lower = NBT.compound([
            "palette": .list(type: 8, [.string("mod:ashen"), .string("mod:mist")]),
            "data": .longs([0xaaaa_aaaa_aaaa_aaaa]), "mod:weather": .long(42),
        ])
        let upper = NBT.compound(["palette": .list(type: 8, [.string("minecraft:warped_forest")])])
        let fixture = try chunk(dimension: "minecraft:the_nether", biomes: [1: lower, 3: upper], target: 2)
        let written = try AnvilWriter.patch(fixture.root, column: fixture.column, patches: fixture.patches)
        XCTAssertEqual(biomes(written, at: 2), lower)
        XCTAssertEqual(biomes(written, at: 1), lower)
        XCTAssertEqual(biomes(written, at: 3), upper)
        let reloaded = try AnvilReader.column(written, address: fixture.column.address, sourceBytes: 0, fingerprint: 0)
        XCTAssertEqual(reloaded.biomes?[2]?.palette, ["mod:ashen", "mod:mist"])
        XCTAssertEqual(reloaded.biomes?[2]?.indices, (0..<64).map { UInt16($0 % 2) })
        XCTAssertEqual(written["mod:root"], .long(7))
    }

    func testFallbackMatchesEachVanillaDimensionAndColumnCreation() throws {
        for (dimension, name) in [
            ("minecraft:overworld", "minecraft:plains"), ("minecraft:the_nether", "minecraft:nether_wastes"), ("minecraft:the_end", "minecraft:the_end"),
        ] {
            let fixture = try chunk(dimension: dimension, biomes: [:], target: 1)
            let written = try AnvilWriter.patch(fixture.root, column: fixture.column, patches: fixture.patches, dimension: dimension)
            XCTAssertEqual(biomes(written, at: 1)?["palette"], .list(type: 8, [.string(name)]))
            let created = try AnvilWriter.emptyRoot(fixture.column, dimension: dimension)
            XCTAssertEqual(biomes(created, at: 1), biomes(written, at: 1))
        }
    }

    func testUnknownDimensionWithoutSavedBiomesRejectsTheWrite() throws {
        let fixture = try chunk(dimension: "minecraft:overworld", biomes: [:], target: 1)
        XCTAssertThrowsError(try AnvilWriter.patch(fixture.root, column: fixture.column, patches: fixture.patches))
        XCTAssertThrowsError(try AnvilWriter.patch(fixture.root, column: fixture.column, patches: fixture.patches, dimension: "mod:sky"))
        XCTAssertThrowsError(try AnvilWriter.emptyRoot(fixture.column, dimension: "mod:sky"))
        let saved = NBT.compound(["palette": .list(type: 8, [.string("mod:sky_biome")])])
        let known = try chunk(dimension: "minecraft:overworld", biomes: [0: saved], target: 1)
        let written = try AnvilWriter.patch(known.root, column: known.column, patches: known.patches, dimension: "mod:sky")
        XCTAssertEqual(biomes(written, at: 1), saved)
    }

    func testSaveUndoSaveAndRedoPreserveTheNetherBiomeAndForeignFields() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let level = NBT.compound(["Data": .compound(["DataVersion": .int(3955)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let dimension = world.appendingPathComponent("DIM-1")
        let fixture = try chunk(dimension: "minecraft:the_nether", biomes: [:], target: 1)
        try AnvilWriter.write([fixture.column.address: try NBTWriter.encode(fixture.root)], to: dimension.appendingPathComponent("region"))
        let reader = AnvilReader(world: dimension)
        let original = try XCTUnwrap(reader.documentSource(fixture.column.address))
        let document = WorldDocument(world: dimension, persistence: DocumentPersistence.world(dimension)) { address in
            address == original.column.address ? original : nil
        }
        let point = BlockPosition(x: 2, y: 17, z: 3)
        _ = try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:stone", properties: [:]), id: UUID())
        _ = try await document.save()
        let saved = try XCTUnwrap(reader.read(point.column))
        XCTAssertEqual(saved.biomes?[1]?.palette, ["minecraft:nether_wastes"])
        XCTAssertEqual(saved.sections[1]?.state(2, 1, 3).name, "minecraft:stone")
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        let undone = try XCTUnwrap(reader.read(point.column))
        XCTAssertEqual(undone.sections[1]?.state(2, 1, 3), .air)
        XCTAssertEqual(undone.biomes?[1]?.palette, ["minecraft:nether_wastes"])
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        let redone = try XCTUnwrap(reader.read(point.column))
        XCTAssertEqual(redone.sections[1]?.state(2, 1, 3).name, "minecraft:stone")
        XCTAssertEqual(redone.biomes?[1]?.palette, ["minecraft:nether_wastes"])
        var decoder = NBTReader(try AnvilReader.payload(XCTUnwrap(reader.source(point.column))))
        XCTAssertEqual(try decoder.read()["mod:root"], .long(7))
    }

    func testInvalidSectionCoordinatesRejectThePatchWithoutIntegerConversion() throws {
        let fixture = try chunk(dimension: "minecraft:overworld", biomes: [:], target: 1)
        let page = try XCTUnwrap(fixture.patches[1])
        XCTAssertThrowsError(try AnvilWriter.patch(fixture.root, column: fixture.column, patches: [Int.max: page], dimension: "minecraft:overworld"))
        XCTAssertThrowsError(try AnvilWriter.patch(fixture.root, column: fixture.column, patches: [2: page], dimension: "minecraft:overworld"))
    }

    private func biomes(_ root: NBT, at y: Int) -> NBT? {
        root["sections"]?.items.first { $0["Y"]?.integer == y }?["biomes"]
    }

    private func chunk(dimension: String, biomes: [Int: NBT], target: Int) throws -> (root: NBT, column: ChunkColumn, patches: [Int: PagePatch]) {
        let address = ColumnAddress(x: 0, z: 0)
        let empty = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        let generated = try AnvilWriter.emptyRoot(empty, dimension: dimension, height: WorldHeight(minimum: 0, height: 256))
        guard case .compound(var fields) = generated else { throw WorldError.invalid("Expected a chunk compound") }
        fields["sections"] = .list(
            type: 10,
            biomes.keys.sorted().map { y in
                .compound([
                    "Y": .byte(Int8(y)), "block_states": AnvilWriter.blockStates(SectionPage(y: y, palette: [.air], indices: Array(repeating: 0, count: 4096))),
                    "biomes": biomes[y]!,
                ])
            })
        fields["mod:root"] = .long(7)
        let root = NBT.compound(fields)
        let original = try AnvilReader.column(root, address: address, sourceBytes: 0, fingerprint: 0)
        let page = SectionPage(y: target, palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 4096))
        let column = ChunkColumn(
            address: address, dataVersion: original.dataVersion, sections: original.sections.merging([target: page]) { _, new in new }, sourceBytes: 0,
            fingerprint: 0, biomes: original.biomes, generationStatus: original.generationStatus)
        return (root, column, [target: PagePatch(page: page, removedObjects: [])])
    }
}
