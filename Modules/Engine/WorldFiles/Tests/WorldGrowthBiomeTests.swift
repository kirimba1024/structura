import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class WorldGrowthBiomeTests: XCTestCase {
    func testNewCustomColumnsUseOnlyTheSavedUniformBiomeAndHeight() async throws {
        for generator: NBT in [
            .compound(["type": .string("minecraft:flat"), "settings": .compound(["biome": .string("test:meadow")])]),
            .compound(["type": .string("minecraft:noise"), "biome_source": .compound(["type": .string("minecraft:fixed"), "biome": .string("test:meadow")])]),
        ] {
            let fixture = try GrowthBiomeFixture(generator: generator)
            defer { fixture.remove() }
            let document = fixture.document()
            let point = BlockPosition(x: 33, y: 500, z: 1)
            let area = BlockSelection(point, point)
            let created = try await document.createColumns(area, id: UUID())
            XCTAssertEqual(created.changedBlocks, 1)
            let filled = try await document.fill(area, with: SaveWorldFixture.glass, id: UUID())
            XCTAssertEqual(filled.changedBlocks, 1)
            let saved = try await document.save()
            XCTAssertEqual(saved.view.stateDigest, filled.view.stateDigest)
            let column = try XCTUnwrap(AnvilReader(world: fixture.dimension).read(point.column))
            XCTAssertEqual(column.sections.count, 48)
            XCTAssertEqual(column.sections[point.section]?.state(1, 4, 1), SaveWorldFixture.glass)
            XCTAssertEqual(Set(column.biomes?.values.flatMap(\.palette) ?? []), ["test:meadow"])
            XCTAssertEqual(try Data(contentsOf: fixture.level), fixture.levelBytes)
        }
    }

    func testAnUnknownCustomBiomeBlocksCreationBeforeHistoryButKeepsExistingEdits() async throws {
        let fixture = try GrowthBiomeFixture(generator: nil)
        defer { fixture.remove() }
        let document = fixture.document()
        let point = BlockPosition(x: 33, y: 1, z: 1)
        do {
            _ = try await document.createColumns(BlockSelection(point, point), id: UUID())
            XCTFail("Unknown biome was guessed")
        } catch { XCTAssertTrue(error.localizedDescription.contains("biome"), error.localizedDescription) }
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertNil(try AnvilReader(world: fixture.dimension).source(point.column))
        let edited = try await document.fill(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point), with: SaveWorldFixture.glass, id: UUID())
        XCTAssertEqual(edited.changedBlocks, 1)
        let saved = try await document.save()
        XCTAssertEqual(saved.view.stateDigest, edited.view.stateDigest)
        XCTAssertEqual(try AnvilReader(world: fixture.dimension).read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass)
        XCTAssertEqual(try Data(contentsOf: fixture.level), fixture.levelBytes)
    }
}

private final class GrowthBiomeFixture: Sendable {
    let base: SaveWorldFixture
    let dimension: URL
    let level: URL
    let levelBytes: Data

    init(generator: NBT?) throws {
        base = try SaveWorldFixture()
        dimension = base.world.appendingPathComponent("dimensions/test/tall")
        let regions = dimension.appendingPathComponent("region")
        try FileManager.default.createDirectory(at: regions, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: base.world.appendingPathComponent("region/r.0.0.mca"), to: regions.appendingPathComponent("r.0.0.mca"))
        var fields: [String: NBT] = ["type": .compound(["min_y": .int(-128), "height": .int(768)])]
        fields["generator"] = generator
        let metadata: NBT = .compound([
            "Data": .compound(["DataVersion": .int(3955), "WorldGenSettings": .compound(["dimensions": .compound(["test:tall": .compound(fields)])])])
        ])
        level = base.world.appendingPathComponent("level.dat")
        levelBytes = try Deflater.encode(NBTWriter.encode(metadata), gzip: true)
        try levelBytes.write(to: level)
    }
    func document() -> WorldDocument {
        let backing = DocumentPersistence.world(dimension)
        return WorldDocument(world: dimension, persistence: backing) { try backing.source($0) }
    }
    func remove() { base.remove() }
}
