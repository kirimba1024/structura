import Batch
import Document
import Formats
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class ModernWorldTests: XCTestCase {
    func testRootOpeningResolvesOverworldAndListsBuiltinAndNestedCustomDimensions() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        for path in ["minecraft/the_nether", "minecraft/the_end", "test/caves/deep"] {
            try FileManager.default.createDirectory(at: world.root.appendingPathComponent("dimensions/" + path + "/region"), withIntermediateDirectories: true)
        }
        let directory = try WorldDirectory(world.root)
        XCTAssertEqual(directory.dimension.storage, world.overworld)
        XCTAssertEqual(directory.relativePath, "dimensions/minecraft/overworld")
        XCTAssertEqual(Set(try directory.dimensions().map(\.id)), Set(["minecraft:overworld", "minecraft:the_nether", "minecraft:the_end", "test:caves/deep"]))
        XCTAssertEqual(try DocumentOpening.storage(world.root), try DocumentOpening.storage(world.overworld))
        let opening = try world.open()
        XCTAssertEqual(opening.world, world.overworld)
        XCTAssertEqual(opening.profileWorld?.path, world.root.path)
        XCTAssertEqual(opening.dimensionID, "minecraft:overworld")
        XCTAssertEqual(opening.location.name, "Modern world")
        XCTAssertEqual(opening.height, .overworld)
        XCTAssertEqual(try AnvilReader(world: opening.world).read(ColumnAddress(x: 0, z: 0))?.dataVersion, 4786)
    }

    func testBothOverworldLayoutsAndDuplicateNetherAreRejectedWithoutChangingData() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        let before = try Data(contentsOf: world.levelFile)
        try FileManager.default.createDirectory(at: world.root.appendingPathComponent("region"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try world.open()) { XCTAssertTrue($0.localizedDescription.contains("ambiguous")) }
        try FileManager.default.removeItem(at: world.root.appendingPathComponent("region"))
        for path in ["DIM-1", "dimensions/minecraft/the_nether"] {
            try FileManager.default.createDirectory(at: world.root.appendingPathComponent(path + "/region"), withIntermediateDirectories: true)
        }
        XCTAssertThrowsError(try world.open()) { XCTAssertTrue($0.localizedDescription.contains("Nether")) }
        XCTAssertEqual(try Data(contentsOf: world.levelFile), before)
    }

    func testExternalGenerationSettingsSupplyExactHeightAndEnabledPackPriority() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        try world.writeGeneration(type: .compound(["min_y": .int(-128), "height": .int(768)]))
        XCTAssertEqual(try world.open().height, WorldHeight(minimum: -128, height: 768))
        let file = world.root.appendingPathComponent("datapacks/tall/data/test/dimension_type/tall.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\"min_y\":-64,\"height\":1024}".utf8).write(to: file)
        try world.writeGeneration(type: .string("test:tall"))
        try world.writeLevel(extra: ["DataPacks": .compound(["Enabled": .list(type: 8, [.string("vanilla"), .string("file/tall")])])])
        XCTAssertEqual(try world.open().height, WorldHeight(minimum: -64, height: 1024))
        try world.writeLevel(extra: ["DataPacks": .compound(["Enabled": .list(type: 8, [.string("vanilla")])])])
        XCTAssertThrowsError(try world.open()) { XCTAssertTrue($0.localizedDescription.contains("test:tall")) }
    }

    func testMissingMalformedAndOversizedGenerationSettingsNeverFallBackToVanilla() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        let level = try Data(contentsOf: world.levelFile)
        try FileManager.default.removeItem(at: world.generationFile)
        XCTAssertThrowsError(try world.open()) { XCTAssertTrue($0.localizedDescription.contains("world_gen_settings.dat")) }
        for value in [NBT.compound([:]), .compound(["data": .compound(["dimensions": .compound([:])])])] {
            try ModernWorld.write(value, to: world.generationFile)
            XCTAssertThrowsError(try world.open())
        }
        let broken = Data("broken NBT".utf8)
        try broken.write(to: world.generationFile)
        XCTAssertThrowsError(try world.open()) { XCTAssertTrue($0.localizedDescription.contains("world_gen_settings.dat")) }
        XCTAssertEqual(try Data(contentsOf: world.generationFile), broken)
        let handle = try FileHandle(forWritingTo: world.generationFile)
        try handle.truncate(atOffset: 64 << 20)
        try handle.close()
        XCTAssertThrowsError(try world.open()) { XCTAssertTrue($0.localizedDescription.contains("8 MiB")) }
        XCTAssertEqual(try world.generationFile.resourceValues(forKeys: [.fileSizeKey]).fileSize, 64 << 20)
        XCTAssertEqual(try Data(contentsOf: world.levelFile), level)
    }

    func testEmbeddedAndExternalGenerationSettingsAreNotChosenSilently() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        try world.writeLevel(extra: ["WorldGenSettings": .compound(["dimensions": .compound([:])])])
        XCTAssertThrowsError(try world.open()) { XCTAssertTrue($0.localizedDescription.contains("ambiguous")) }
    }

    func testReferencedLocalPlayerSetsCameraAndCatalogReadsTheNewDirectory() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        try world.writePlayer()
        try world.writeLevel(extra: ["singleplayer_uuid": ModernWorld.identity])
        let opening = try world.open()
        XCTAssertEqual(opening.location.position, SIMD3(8.25, 72.12, -9.75))
        XCTAssertEqual(opening.location.yaw, 35)
        XCTAssertEqual(opening.location.pitch, -10)
        let catalog = try PlayerStorage.catalog(world.overworld)
        XCTAssertTrue(catalog.issues.isEmpty)
        let player = try XCTUnwrap(catalog.items.first)
        XCTAssertEqual(player.id, ModernWorld.uuid)
        XCTAssertEqual(player.name, "Local player")
        XCTAssertFalse(player.nested)
        XCTAssertEqual(player.file.resolvingSymlinksInPath(), world.playerFile.resolvingSymlinksInPath())
        XCTAssertEqual(player.player["ModField"], .long(42))
        XCTAssertEqual(player.dataVersion, 4786)
    }

    func testNewSpawnIsUsedOnlyInItsDimensionAndPlayerPositionDoesNotCrossDimensions() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        let spawn = NBT.compound(["dimension": .string("minecraft:overworld"), "pos": .ints([12, 64, -7]), "yaw": .float(25), "pitch": .float(0)])
        try world.writeLevel(extra: ["spawn": spawn])
        XCTAssertEqual(try world.open().location.position, SIMD3(12, 72, -7))
        XCTAssertEqual(try world.open().location.yaw, 25)
        XCTAssertEqual(try world.open().location.pitch, 0)
        let nether = world.root.appendingPathComponent("dimensions/minecraft/the_nether")
        try FileManager.default.createDirectory(at: nether.appendingPathComponent("region"), withIntermediateDirectories: true)
        XCTAssertEqual(try AnvilReader(world: nether).location().position, SIMD3(0, 80, 0))
        try world.writePlayer(dimension: "minecraft:the_nether")
        try world.writeLevel(extra: ["spawn": spawn, "singleplayer_uuid": ModernWorld.identity])
        XCTAssertEqual(try world.open().location.position, SIMD3(12, 72, -7))
        XCTAssertEqual(try AnvilReader(world: nether).location().position, SIMD3(8.25, 72.12, -9.75))
        try world.writeLevel(extra: ["spawn": .compound(["dimension": .string("minecraft:overworld"), "pos": .ints([1, 2])])])
        XCTAssertThrowsError(try world.open())
    }

    func testMissingOrMismatchedLocalProfileKeepsHealthyProfilesAndReportsItsFile() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        try world.writePlayer()
        let healthy = world.playerFile.deletingLastPathComponent().appendingPathComponent("healthy.dat")
        try FileManager.default.copyItem(at: world.playerFile, to: healthy)
        try world.writeLevel(extra: ["singleplayer_uuid": ModernWorld.identity])
        try FileManager.default.removeItem(at: world.playerFile)
        var catalog = try PlayerStorage.catalog(world.root)
        XCTAssertEqual(catalog.items.count, 1)
        XCTAssertEqual(catalog.issues.map(\.file), [world.playerFile.resolvingSymlinksInPath()])
        let missing = try world.open()
        XCTAssertEqual(missing.location.position, SIMD3(0, 104, 0))
        XCTAssertEqual(missing.openingIssues.map { $0.file.path }, [world.playerFile.path])
        try world.writePlayer(identity: .ints([1, 2, 3, 4]))
        catalog = try PlayerStorage.catalog(world.root)
        XCTAssertEqual(catalog.items.count, 1)
        XCTAssertTrue(
            catalog.issues.contains {
                $0.file.resolvingSymlinksInPath().path == world.playerFile.resolvingSymlinksInPath().path && $0.message.contains("UUID")
            }, catalog.issues.map(\.description).joined(separator: "; "))
        let mismatched = try world.open()
        XCTAssertEqual(mismatched.location.position, SIMD3(0, 104, 0))
        XCTAssertTrue(mismatched.openingIssues[0].message.contains("UUID"))
        try world.writePlayer()
        let invalidPosition = try NBTPath("Pos").replacing(in: WorldMetadata.read(world.playerFile), with: .list(type: 6, [.double(1), .double(2)]))
        try ModernWorld.write(invalidPosition, to: world.playerFile)
        let invalid = try world.open()
        XCTAssertEqual(invalid.location.position, SIMD3(0, 104, 0))
        XCTAssertTrue(invalid.openingIssues[0].message.contains("Pos"))
    }

    func testInvalidUUIDAndBothLocalPlayerFormatsReportMetadataButKeepOtherProfiles() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        try world.writePlayer()
        for extra in [["singleplayer_uuid": NBT.string("../escape")], ["singleplayer_uuid": ModernWorld.identity, "Player": .compound([:])]] {
            try world.writeLevel(extra: extra)
            XCTAssertThrowsError(try world.open())
            let catalog = try PlayerStorage.catalog(world.root)
            XCTAssertEqual(catalog.items.count, 1)
            XCTAssertEqual(catalog.issues.map(\.file), [world.levelFile.resolvingSymlinksInPath()])
        }
    }

    func testBothPlayerDirectoriesReportTheInactiveDirectoryAndKeepModernProfiles() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        try world.writePlayer()
        let old = world.root.appendingPathComponent("playerdata")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("old profile".utf8).write(to: old.appendingPathComponent("old.dat"))
        let catalog = try PlayerStorage.catalog(world.root)
        XCTAssertEqual(catalog.items.count, 1)
        XCTAssertEqual(catalog.issues.map(\.file), [old.resolvingSymlinksInPath()])
        XCTAssertTrue(catalog.issues[0].message.contains("players/data"))
    }

    func testNewVersionPlayerAndChunkWritesAreRejectedBeforeChangingFiles() async throws {
        let world = try ModernWorld()
        defer { world.remove() }
        try world.writePlayer()
        let profile = try XCTUnwrap(PlayerStorage.list(world.root).first)

        let before = try Data(contentsOf: world.playerFile)
        let level = try Data(contentsOf: world.levelFile)
        XCTAssertThrowsError(try PlayerStorage.save(profile, profile.player)) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
        XCTAssertThrowsError(try AnvilReader(world: world.overworld).growthVersion())
        let store = WorldStore(world: world.overworld)
        let document = WorldDocument(world: world.overworld, persistence: DocumentPersistence.world(world.overworld)) { try await store.documentSource($0) }
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let box = BlockSelection(point, point)
        do {
            _ = try await document.fill(box, with: BlockState.air, id: UUID())
            _ = try await document.save()
            XCTFail("Saved an unsupported chunk version")
        } catch { XCTAssertTrue(error.localizedDescription.contains("1.21.1"), error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: world.playerFile), before)
        XCTAssertEqual(try Data(contentsOf: world.levelFile), level)
        XCTAssertEqual(try AnvilReader(world: world.overworld).read(point.column)?.sections[0]?.state(0, 0, 0).name, "minecraft:stone")
    }

    func testSupportedPlayerNBTInTheNewDirectorySavesWithBackupAndPreservesWorldMetadata() throws {
        let world = try ModernWorld()
        defer { world.remove() }
        try world.writePlayer(version: 3955)
        let value = try XCTUnwrap(PlayerStorage.list(world.root).first)
        let metadata = try Data(contentsOf: world.levelFile)

        let updated = try NBTPath("ModField").replacing(in: value.player, with: .long(43))
        try PlayerStorage.save(value, updated)
        XCTAssertEqual(try WorldMetadata.read(world.playerFile), updated)
        XCTAssertEqual(try Data(contentsOf: world.levelFile), metadata)
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.root.appendingPathComponent("drafts").path))
    }

    func testBatchWorldRootAndExplicitOverworldReadTheSameBlocksWithoutWritingSource() async throws {
        let world = try ModernWorld()
        defer { world.remove() }
        let before = try Data(contentsOf: world.overworld.appendingPathComponent("region/r.0.0.mca"))
        for (index, input) in [world.root, world.overworld].enumerated() {
            let output = world.root.appendingPathComponent("selection-\(index).nbt")
            let request = try BatchRequest(["trim", "--input", input.path, "--output", output.path, "--selection", "0,0,0:0,0,0"])
            _ = try await NativeBatch.run(request)
            let result = try StructureSource(file: output).clipboard
            XCTAssertEqual(result.size, SIMD3(1, 1, 1))
            XCTAssertEqual(result.palette[Int(result.indices[0])].name, "minecraft:stone")
            XCTAssertEqual(result.dataVersion, 4786)
        }
        XCTAssertEqual(try Data(contentsOf: world.overworld.appendingPathComponent("region/r.0.0.mca")), before)
    }

    func testBatchEditingKeepsUnsupportedWorldReadOnlyWithoutCreatingOutput() async throws {
        let world = try ModernWorld()
        defer { world.remove() }
        let region = world.overworld.appendingPathComponent("region/r.0.0.mca")
        let before = try Data(contentsOf: region)
        let output = world.root.appendingPathComponent("edited.nbt")
        let request = try BatchRequest(["fill", "--input", world.root.path, "--output", output.path, "--selection", "0,0,0:0,0,0", "--block", "air"])
        do {
            _ = try await NativeBatch.run(request)
            XCTFail("Batch bypassed the world editing rules")
        } catch { XCTAssertTrue(error.localizedDescription.contains("1.21.1"), error.localizedDescription) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(try Data(contentsOf: region), before)
    }

    @MainActor func testDocumentSessionOpensRootAndExplicitDimensionWithTheSameDraftIdentityWithoutAWindow() async throws {
        let world = try ModernWorld()
        let drafts = world.root.deletingLastPathComponent().appendingPathComponent("structura-modern-drafts-" + UUID().uuidString)
        defer {
            world.remove()
            try? FileManager.default.removeItem(at: drafts)
        }
        let metadata = try Data(contentsOf: world.levelFile)
        let assets = try LaunchOptions([]).assetURL()
        let options = try LaunchOptions(["--no-cache", "--logs", drafts.path, "--assets", assets.path])
        let session = DocumentSession(options: options)
        session.resourcePacks = []
        session.open(world.root)
        await session.waitForOpening()
        let first = try XCTUnwrap(session.editing, session.details)
        XCTAssertFalse(first.canSaveToSource)
        XCTAssertFalse(EditorCommand.save.enabled(in: first))
        XCTAssertTrue(first.saveRestriction?.contains("4786") == true)
        do {
            try await first.saveAccepted()
            XCTFail("Unsupported world Save must be rejected before writing")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Export a selection")) }
        let before = await first.document.archive.world
        XCTAssertEqual(before, world.overworld.standardizedFileURL.path)
        XCTAssertEqual(session.dimensionID, "minecraft:overworld")
        XCTAssertEqual(session.dimensions.map(\.id), ["minecraft:overworld"])
        XCTAssertNotNil(session.renderer)
        let column = try await first.document.column(ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(column?.sections[0]?.state(0, 0, 0).name, "minecraft:stone")
        session.open(world.overworld)
        await session.waitForOpening()
        let second = try XCTUnwrap(session.editing, session.details)
        let after = await second.document.archive.world
        XCTAssertEqual(after, before)
        let status = await second.document.status()
        XCTAssertFalse(status.isDirty)
        await session.shutdown()
        XCTAssertEqual(try Data(contentsOf: world.levelFile), metadata)
    }

    @MainActor func testBrokenLocalPlayerDoesNotBlockTheWorldOrHealthyProfilesAndIsVisibleInIssues() async throws {
        let world = try ModernWorld()
        let drafts = world.root.deletingLastPathComponent().appendingPathComponent("structura-modern-drafts-" + UUID().uuidString)
        defer {
            world.remove()
            try? FileManager.default.removeItem(at: drafts)
        }
        try world.writePlayer()
        let healthy = world.playerFile.deletingLastPathComponent().appendingPathComponent("healthy.dat")
        let healthyData = try NBTPath("UUID").replacing(in: WorldMetadata.read(world.playerFile), with: .ints([1, 2, 3, 4]))
        try ModernWorld.write(healthyData, to: healthy)
        let broken = Data("broken local player".utf8)
        try broken.write(to: world.playerFile)
        try world.writeLevel(extra: [
            "singleplayer_uuid": ModernWorld.identity,
            "spawn": .compound([
                "dimension": .string("minecraft:overworld"), "pos": .ints([12, 70, 99]), "yaw": .float(25), "pitch": .float(0),
            ]),
        ])
        let metadata = try Data(contentsOf: world.levelFile)
        let assets = try LaunchOptions([]).assetURL()
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", drafts.path, "--assets", assets.path]))
        session.resourcePacks = []
        session.open(world.root)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        XCTAssertEqual(session.camera.position, SIMD3(12, 78, 99))
        XCTAssertTrue(
            session.issues.issues.contains { $0.text.contains("Unable to read local player") && $0.text.contains(world.playerFile.lastPathComponent) },
            session.issues.details)
        await session.players.reload()
        XCTAssertEqual(session.players.players.map(\.id), ["healthy"])
        XCTAssertEqual(session.players.selected?.player, healthyData)
        XCTAssertTrue(session.players.readIssues.isEmpty)
        let selected = await session.players.choose(ModernWorld.uuid)
        XCTAssertFalse(selected)
        XCTAssertEqual(session.players.chosen, "healthy")
        XCTAssertEqual(session.players.readIssues.map { $0.file.resolvingSymlinksInPath().path }, [world.playerFile.resolvingSymlinksInPath().path])
        await session.shutdown()
        XCTAssertEqual(try Data(contentsOf: world.levelFile), metadata)
        XCTAssertEqual(try Data(contentsOf: world.playerFile), broken)
        XCTAssertEqual(try WorldMetadata.read(healthy), healthyData)
    }
}

private struct ModernWorld {
    static let identity = NBT.ints([0x1234_5678, 0x1234_1234, 0x1234_1234, 0x5678_9abc])
    static let uuid = "12345678-1234-1234-1234-123456789abc"
    let root: URL
    var overworld: URL { root.appendingPathComponent("dimensions/minecraft/overworld") }
    var levelFile: URL { root.appendingPathComponent("level.dat") }
    var generationFile: URL { root.appendingPathComponent("data/minecraft/world_gen_settings.dat") }
    var playerFile: URL { root.appendingPathComponent("players/data/" + Self.uuid + ".dat") }

    init() throws {
        root = try makeTestWorld()
        try FileManager.default.createDirectory(at: overworld, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: root.appendingPathComponent("region"), to: overworld.appendingPathComponent("region"))
        let address = ColumnAddress(x: 0, z: 0)
        let source = try XCTUnwrap(AnvilReader(world: overworld).source(address))
        var reader = NBTReader(try AnvilReader.payload(source))
        let chunk = try NBTPath("DataVersion").replacing(in: reader.read(), with: .int(4786))
        try AnvilWriter.write([address: NBTWriter.encode(chunk)], to: overworld.appendingPathComponent("region"))
        try writeLevel()
        try writeGeneration()
    }

    static func write(_ value: NBT, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Deflater.encode(NBTWriter.encode(value), gzip: true).write(to: file)
    }

    func writeLevel(extra: [String: NBT] = [:]) throws {
        let fields: [String: NBT] = ["DataVersion": .int(4786), "LevelName": .string("Modern world"), "ModLevel": .long(99)]
        try Self.write(.compound(["Data": .compound(fields.merging(extra) { _, new in new })]), to: levelFile)
    }

    func writeGeneration(type: NBT = .string("minecraft:overworld")) throws {
        try Self.write(
            .compound([
                "DataVersion": .int(4786),
                "data": .compound([
                    "dimensions": .compound([
                        "minecraft:overworld": .compound(["type": type])
                    ])
                ]),
            ]), to: generationFile)
    }

    func writePlayer(identity: NBT = identity, dimension: String = "minecraft:overworld", version: Int32 = 4786) throws {
        try Self.write(
            .compound([
                "DataVersion": .int(version), "UUID": identity, "Dimension": .string(dimension), "ModField": .long(42),
                "Pos": .list(type: 6, [.double(8.25), .double(70.5), .double(-9.75)]), "Rotation": .list(type: 5, [.float(35), .float(-10)]),
            ]), to: playerFile)
    }

    func open() throws -> DocumentOpening {
        try DocumentOpening(root, region: nil, paletteIndex: 0)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
