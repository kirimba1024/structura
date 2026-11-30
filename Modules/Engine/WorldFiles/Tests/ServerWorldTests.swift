import Document
import Formats
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class ServerWorldTests: XCTestCase {
    func testCompletedJava113StatusesReadTerrainWithoutChangingTheStoredStatus() throws {
        for version in [1451, 1519, 1631, 1905, 1910] {
            for status in ["postprocessed", "fullchunk", "minecraft:postprocessed", "minecraft:fullchunk"] {
                let bytes = try NBTWriter.encode(legacyChunk(version: version, status: status))
                let source = ChunkSource(compression: 3, payload: bytes, external: false)
                let column = try AnvilReader.decode(source, address: .init(x: 0, z: 0))
                XCTAssertEqual(column.dataVersion, version)
                XCTAssertEqual(column.generationStatus, status)
                XCTAssertTrue(column.isFullyGenerated)
                XCTAssertEqual(column.sections[0]?.palette.first?.name, "minecraft:stone")
                XCTAssertEqual(try AnvilReader.payload(source), bytes)
            }
        }
    }

    func testIncompleteAndForeignStatusesAreNeverPresentedAsCompletedTerrain() throws {
        for version in [1519, 3955] {
            for status in ["empty", "base", "carved", "decorated", "finalized", "mod:full", "minecraft:minecraft:full"] {
                XCTAssertThrowsError(
                    try AnvilReader.column(legacyChunk(version: version, status: status), address: .init(x: 0, z: 0), sourceBytes: 0, fingerprint: 0)
                ) {
                    guard case WorldError.notGenerated = $0 else { return XCTFail($0.localizedDescription) }
                }
            }
        }
    }

    func testLegacyStatusesAreNotAcceptedAfterTheGameRenamedThem() throws {
        for version in [1911, 3955] {
            for status in ["postprocessed", "fullchunk"] {
                XCTAssertThrowsError(
                    try AnvilReader.column(legacyChunk(version: version, status: status), address: .init(x: 0, z: 0), sourceBytes: 0, fingerprint: 0)
                ) {
                    guard case WorldError.notGenerated = $0 else { return XCTFail($0.localizedDescription) }
                }
            }
        }
    }

    func testSplitServerDimensionsAreListedFromEveryDimensionAndOpenTheirOwnMetadata() throws {
        let server = try ServerWorld()
        defer { server.remove() }
        let expected = ["minecraft:overworld": server.overworld, "minecraft:the_nether": server.nether, "minecraft:the_end": server.end]
        for (input, id, height) in [
            (server.overworld, "minecraft:overworld", WorldHeight.overworld),
            (server.netherRoot, "minecraft:the_nether", WorldHeight(minimum: 0, height: 128)),
            (server.nether, "minecraft:the_nether", WorldHeight(minimum: 0, height: 128)),
            (server.endRoot, "minecraft:the_end", WorldHeight(minimum: 0, height: 256)),
            (server.end, "minecraft:the_end", WorldHeight(minimum: 0, height: 256)),
        ] {
            let directory = try WorldDirectory(input)
            let dimensions = try directory.dimensions()
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: dimensions.map { ($0.id, $0.storage) }), expected)
            var reads: [URL] = []
            let opening = try DocumentOpening(input, region: nil, paletteIndex: 0) { file in
                reads.append(file)
                return try WorldMetadata.read(file)
            }
            XCTAssertEqual(reads.map(\.path), [directory.root.appendingPathComponent("level.dat").path])
            XCTAssertEqual(opening.world, expected[id])
            XCTAssertEqual(opening.dimensionID, id)
            XCTAssertEqual(opening.profileWorld, URL(fileURLWithPath: server.overworld.resolvingSymlinksInPath().path, isDirectory: true))
            XCTAssertEqual(opening.height, height)
            XCTAssertEqual(opening.location.position, SIMD3(12, 72, -7))
            XCTAssertEqual(try AnvilReader(world: opening.world).read(.init(x: 0, z: 0))?.sections[0]?.palette.first?.name, server.blocks[id])
        }
        try server.verifyUnchanged()
    }

    func testOpenRejectsAnInvalidVersionFromTheLevelSnapshot() throws {
        let server = try ServerWorld()
        defer { server.remove() }
        let level = server.overworld.appendingPathComponent("level.dat")
        let invalid = try NBTPath("Data.DataVersion").replacing(in: WorldMetadata.read(level), with: .int(0))
        try Deflater.encode(NBTWriter.encode(invalid), gzip: true).write(to: level)
        XCTAssertThrowsError(try DocumentOpening(server.overworld, region: nil, paletteIndex: 0)) {
            XCTAssertEqual($0.localizedDescription, "level.dat has no valid DataVersion")
        }
    }

    func testSplitDimensionsShareTheOverworldProfilesAndServerNameCache() throws {
        let server = try ServerWorld()
        defer { server.remove() }
        let id = "12345678-1234-1234-1234-123456789abc"
        let file = server.overworld.appendingPathComponent("playerdata/" + id + ".dat")
        let profile: NBT = .compound([
            "DataVersion": .int(3955), "UUID": .ints([0x1234_5678, 0x1234_1234, 0x1234_1234, 0x5678_9abc]),
            "Pos": .list(type: 6, [.double(1), .double(70), .double(3)]), "mod:foreign": .long(42),
        ])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = try Deflater.encode(NBTWriter.encode(profile), gzip: true)
        try original.write(to: file)
        try JSONSerialization.data(withJSONObject: [["uuid": id, "name": "ServerBuilder"]]).write(to: server.container.appendingPathComponent("usercache.json"))
        for input in [server.overworld, server.netherRoot, server.nether, server.endRoot, server.end] {
            let catalog = try PlayerStorage.catalog(input)
            XCTAssertTrue(catalog.issues.isEmpty, catalog.issues.map(\.description).joined(separator: "; "))
            let player = try XCTUnwrap(catalog.items.first)
            XCTAssertEqual(catalog.items.count, 1)
            XCTAssertEqual(player.id, id)
            XCTAssertEqual(player.name, "ServerBuilder")
            XCTAssertEqual(player.world, URL(fileURLWithPath: server.overworld.resolvingSymlinksInPath().path, isDirectory: true))
            XCTAssertEqual(player.file.resolvingSymlinksInPath().standardizedFileURL, file.resolvingSymlinksInPath().standardizedFileURL)
            XCTAssertEqual(player.player, profile)
        }
        XCTAssertEqual(try Data(contentsOf: file), original)
        try server.verifyUnchanged()
    }

    func testDuplicateVanillaAndSplitDimensionsAreRejectedWithoutChoosingOne() throws {
        for folder in ["DIM-1", "DIM1", "dimensions/minecraft/the_nether"] {
            let server = try ServerWorld()
            defer { server.remove() }
            try FileManager.default.createDirectory(at: server.overworld.appendingPathComponent(folder + "/region"), withIntermediateDirectories: true)
            for input in [server.overworld, server.netherRoot, server.endRoot] {
                XCTAssertThrowsError(try DocumentOpening(input, region: nil, paletteIndex: 0)) {
                    XCTAssertTrue($0.localizedDescription.contains("ambiguous"), $0.localizedDescription)
                }
            }
            try server.verifyUnchanged()
        }
    }

    func testAStandaloneNetherFolderOpensWithoutAnOverworldSibling() throws {
        let server = try ServerWorld()
        defer { server.remove() }
        try FileManager.default.removeItem(at: server.overworld)
        try FileManager.default.removeItem(at: server.endRoot)
        let opening = try DocumentOpening(server.netherRoot, region: nil, paletteIndex: 0)
        XCTAssertEqual(opening.world, server.nether)
        XCTAssertEqual(opening.dimensionID, "minecraft:the_nether")
        XCTAssertEqual(opening.profileWorld, URL(fileURLWithPath: server.netherRoot.resolvingSymlinksInPath().path, isDirectory: true))
        XCTAssertEqual(opening.dimensions, [WorldDimension(id: "minecraft:the_nether", storage: server.nether)])
    }

    func testASuffixAloneDoesNotTurnAnOrdinaryOverworldIntoTheNether() throws {
        let server = try ServerWorld()
        defer { server.remove() }
        let renamed = server.container.appendingPathComponent("Holiday_nether", isDirectory: true)
        try FileManager.default.moveItem(at: server.overworld, to: renamed)
        let opening = try DocumentOpening(renamed, region: nil, paletteIndex: 0)
        XCTAssertEqual(opening.world, renamed)
        XCTAssertEqual(opening.dimensionID, "minecraft:overworld")
        XCTAssertEqual(opening.dimensions, [WorldDimension(id: "minecraft:overworld", storage: renamed)])
    }

    func testASuffixedVanillaWorldKeepsItsOwnTerrainAndNestedDimensions() throws {
        let server = try ServerWorld()
        defer { server.remove() }
        try FileManager.default.removeItem(at: server.overworld)
        let file = server.netherRoot.appendingPathComponent("region")
        try FileManager.default.copyItem(at: server.end.appendingPathComponent("region"), to: file)
        let root = try WorldDirectory(server.netherRoot)
        let nested = try WorldDirectory(server.nether)
        XCTAssertEqual(root.dimension.id, "minecraft:overworld")
        XCTAssertEqual(root.dimension.storage, server.netherRoot)
        XCTAssertEqual(nested.dimension.id, "minecraft:the_nether")
        XCTAssertEqual(nested.profileRoot, server.netherRoot)
        XCTAssertEqual(Set(try root.dimensions().map(\.id)), ["minecraft:overworld", "minecraft:the_nether"])
    }

    func testSiblingWithoutLevelMetadataIsNotInventedAsAnAvailableDimension() throws {
        let server = try ServerWorld()
        defer { server.remove() }
        try FileManager.default.removeItem(at: server.netherRoot.appendingPathComponent("level.dat"))
        let dimensions = try WorldDirectory(server.overworld).dimensions()
        XCTAssertEqual(Set(dimensions.map(\.id)), ["minecraft:overworld", "minecraft:the_end"])
    }

    func testSavingANetherEditChangesOnlyTheSelectedDimensionAndReopensThere() async throws {
        let server = try ServerWorld()
        defer { server.remove() }
        let opening = try DocumentOpening(server.netherRoot, region: nil, paletteIndex: 0)
        let backing = DocumentPersistence.world(opening.world)
        let document = WorldDocument(world: opening.world, persistence: backing) { try backing.source($0) }
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let state = BlockState(name: "minecraft:gold_block", properties: [:])
        _ = try await document.edit([RegionEdit(selection: BlockSelection(point, point), state: state)], label: "Fill", id: UUID())
        _ = try await document.save()
        let reopened = try DocumentOpening(server.netherRoot, region: nil, paletteIndex: 0)
        XCTAssertEqual(reopened.dimensionID, "minecraft:the_nether")
        let column = try XCTUnwrap(AnvilReader(world: reopened.world).read(.init(x: 0, z: 0)))
        XCTAssertEqual(column.sections[0]?.state(1, 1, 1), state)
        let changed = server.nether.appendingPathComponent("region/r.0.0.mca")
        for (file, bytes) in server.original where file != changed { XCTAssertEqual(try Data(contentsOf: file), bytes, file.path) }
    }

    func testFirstNetherEditKeepsOpenedBoundsWhenLevelDatIsMissing() async throws {
        let server = try ServerWorld()
        defer { server.remove() }
        let opening = try DocumentOpening(server.netherRoot, region: nil, paletteIndex: 0)
        XCTAssertEqual(opening.height, WorldHeight(minimum: 0, height: 128))
        let backing = opening.persistence
        let document = WorldDocument(world: opening.world, persistence: backing) { try backing.source($0) }
        let region = opening.world.appendingPathComponent("region/r.0.0.mca")
        let before = try Data(contentsOf: region)
        let level = server.netherRoot.appendingPathComponent("level.dat")
        try FileManager.default.moveItem(at: level, to: server.netherRoot.appendingPathComponent("temporary-level.dat"))
        XCTAssertThrowsError(try WorldDirectory(opening.world))
        XCTAssertThrowsError(try backing.growthInfo())

        let state = BlockState(name: "minecraft:gold_block", properties: [:])
        for y in [opening.height.minimum - 1, opening.height.maximum] {
            let point = BlockPosition(x: 1, y: y, z: 1)
            do {
                _ = try await document.fill(BlockSelection(point, point), with: state, id: UUID())
                XCTFail("Applied an edit beyond the opened dimension at Y=\(y)")
            } catch { XCTAssertTrue(error.localizedDescription.contains("height range"), error.localizedDescription) }
        }
        let refused = await document.status()
        XCTAssertFalse(refused.isDirty)
        XCTAssertFalse(refused.canUndo)
        XCTAssertEqual(try Data(contentsOf: region), before)

        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(point, point), with: state, id: UUID())
        _ = try await document.save()
        let saved = try XCTUnwrap(AnvilReader(world: opening.world).read(.init(x: 0, z: 0)))
        XCTAssertEqual(saved.sections[0]?.state(1, 1, 1), state)
        XCTAssertNil(saved.sections[-1])
        XCTAssertNil(saved.sections[8])
    }

    private func legacyChunk(version: Int, status: String) -> NBT {
        .compound([
            "DataVersion": .int(Int32(version)),
            "Level": .compound([
                "xPos": .int(0), "zPos": .int(0), "Status": .string(status),
                "Sections": .list(type: 10, [.compound(["Y": .byte(0), "Palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])])])]),
            ]),
        ])
    }
}

private struct ServerWorld {
    let container: URL
    let overworld: URL
    let netherRoot: URL
    let endRoot: URL
    var nether: URL { netherRoot.appendingPathComponent("DIM-1") }
    var end: URL { endRoot.appendingPathComponent("DIM1") }
    let blocks = ["minecraft:overworld": "minecraft:stone", "minecraft:the_nether": "minecraft:netherrack", "minecraft:the_end": "minecraft:end_stone"]
    let original: [URL: Data]

    init() throws {
        container = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
            "structura-server-" + UUID().uuidString, isDirectory: true)
        overworld = container.appendingPathComponent("Build Realm", isDirectory: true)
        netherRoot = container.appendingPathComponent("Build Realm_nether", isDirectory: true)
        endRoot = container.appendingPathComponent("Build Realm_the_end", isDirectory: true)
        var originals: [URL: Data] = [:]
        for (root, storage, id, minimum, height) in [
            (overworld, overworld, "minecraft:overworld", -64, 384),
            (netherRoot, netherRoot.appendingPathComponent("DIM-1"), "minecraft:the_nether", 0, 128),
            (endRoot, endRoot.appendingPathComponent("DIM1"), "minecraft:the_end", 0, 256),
        ] {
            let level: NBT = .compound([
                "Data": .compound([
                    "DataVersion": .int(3955), "LevelName": .string(root.lastPathComponent),
                    "spawn": .compound(["dimension": .string(id), "pos": .ints([12, 64, -7]), "yaw": .float(25), "pitch": .float(0)]),
                    "WorldGenSettings": .compound([
                        "dimensions": .compound([id: .compound(["type": .compound(["min_y": .int(Int32(minimum)), "height": .int(Int32(height))])])])
                    ]),
                    "mod:foreign": .long(42),
                ])
            ])
            let regions = storage.appendingPathComponent("region")
            let file = root.appendingPathComponent("level.dat")
            try FileManager.default.createDirectory(at: regions, withIntermediateDirectories: true)
            let bytes = try Deflater.encode(NBTWriter.encode(level), gzip: true)
            try bytes.write(to: file)
            originals[file] = bytes
            let chunk: NBT = .compound([
                "DataVersion": .int(3955), "xPos": .int(0), "zPos": .int(0), "Status": .string("minecraft:full"),
                "sections": .list(
                    type: 10,
                    [.compound(["Y": .byte(0), "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string(blocks[id]!)])])])])]),
            ])
            try AnvilWriter.write([.init(x: 0, z: 0): NBTWriter.encode(chunk)], to: regions)
            let region = regions.appendingPathComponent("r.0.0.mca")
            originals[region] = try Data(contentsOf: region)
        }
        original = originals
    }

    func verifyUnchanged() throws {
        for (file, bytes) in original { XCTAssertEqual(try Data(contentsOf: file), bytes, file.path) }
    }

    func remove() { try? FileManager.default.removeItem(at: container) }
}
