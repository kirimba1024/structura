import Document
import Formats
import MapsCore
import Meshing
import Streaming
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class WorldHeightTests: XCTestCase {
    func testEnabledPackOrderOverridesVanillaAndIgnoresDisabledPacks() throws {
        let world = try HeightWorld()
        defer { world.remove() }
        try world.pack("low", minimum: -64, height: 512)
        try world.pack("high", minimum: -128, height: 768)
        try world.pack("disabled", minimum: 0, height: 1024)
        let level = world.level(type: .string("minecraft:overworld"), enabled: ["vanilla", "file/low", "file/high"])
        XCTAssertEqual(try world.height(level), WorldHeight(minimum: -128, height: 768))
        XCTAssertEqual(try world.height(world.level(type: .string("minecraft:overworld"), enabled: ["file/high", "file/low", "vanilla"])), .overworld)
    }

    func testCustomDirectoryPacksUseLastEnabledDefinitionAndSkipUnreadableDisabledPacks() throws {
        let world = try HeightWorld()
        defer { world.remove() }
        try world.pack("low", minimum: -64, height: 512, id: "test:tall")
        try world.pack("high", minimum: -128, height: 768, id: "test:tall")
        try Data("invalid ZIP".utf8).write(to: world.root.appendingPathComponent("datapacks/disabled.zip"))
        XCTAssertEqual(
            try world.height(world.level(type: .string("test:tall"), enabled: ["vanilla", "file/low", "file/high"])), WorldHeight(minimum: -128, height: 768))
        XCTAssertEqual(
            try world.height(world.level(type: .string("test:tall"), enabled: ["vanilla", "file/high", "file/low"])), WorldHeight(minimum: -64, height: 512))
        XCTAssertThrowsError(try world.height(world.level(type: .string("test:tall"), enabled: ["vanilla"])))
        XCTAssertThrowsError(try world.height(world.level(type: .string("test:tall"), enabled: nil)))
    }

    func testZippedDimensionTypeAndFolderWithoutTheRequestedType() throws {
        let world = try HeightWorld()
        defer { world.remove() }
        try world.pack("unrelated", minimum: 0, height: 256, id: "test:other")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/HeightPack.zip")
        try FileManager.default.copyItem(at: fixture, to: world.root.appendingPathComponent("datapacks/height.zip"))
        let level = world.level(type: .string("test:tall"), enabled: ["vanilla", "file/height.zip", "file/unrelated"])
        XCTAssertEqual(try world.height(level), WorldHeight(minimum: -128, height: 768))
    }

    func testMissingOrMalformedActiveDefinitionReportsItsPackWithoutFallingBack() throws {
        let world = try HeightWorld()
        defer { world.remove() }
        try world.pack("bad", minimum: -64, height: 512)
        let file = world.packFile("bad", id: "minecraft:overworld")
        for bytes in [
            Data("not JSON".utf8), Data("{\"min_y\":false,\"height\":512}".utf8), Data("{\"min_y\":-64.5,\"height\":512}".utf8),
            Data(repeating: 32, count: (1 << 20) + 1),
        ] {
            try bytes.write(to: file)
            XCTAssertThrowsError(try world.height(world.level(type: .string("minecraft:overworld"), enabled: ["vanilla", "file/bad"]))) { error in
                XCTAssertTrue(error.localizedDescription.contains("file/bad"))
                XCTAssertTrue(error.localizedDescription.contains("minecraft:overworld"))
            }
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
        XCTAssertThrowsError(try world.height(world.level(type: .string("minecraft:overworld"), enabled: ["vanilla", "file/missing"]))) { error in
            XCTAssertTrue(error.localizedDescription.contains("file/missing"))
        }
    }

    func testInlineHeightAndBuiltinDimensionsRetainTheirExactLimits() throws {
        let world = try HeightWorld()
        defer { world.remove() }
        XCTAssertEqual(
            try world.height(world.level(type: .compound(["min_y": .int(-2048), "height": .int(4096)]), enabled: nil)),
            WorldHeight(minimum: -2048, height: 4096))
        for id in ["minecraft:the_nether", "minecraft:the_end"] {
            XCTAssertEqual(try world.height(world.level(type: .string(id), enabled: nil)), WorldHeight(minimum: 0, height: 256))
        }
        for (minimum, height) in [(-2049, 4096), (-64, 0), (-64, 385), (0, 4096), (-128, Int.max)] {
            let type = NBT.compound(["min_y": .long(Int64(minimum)), "height": .long(Int64(height))])
            XCTAssertThrowsError(try world.height(world.level(type: type, enabled: nil)))
        }
    }

    func testActiveOverlaysAndFiltersRefuseToGuessButDisabledMetadataIsIgnored() throws {
        let world = try HeightWorld()
        defer { world.remove() }
        try world.pack("height", minimum: -128, height: 768)
        let metadata = world.root.appendingPathComponent("datapacks/height/pack.mcmeta")
        for field in ["overlays", "filter"] {
            try JSONSerialization.data(withJSONObject: [field: ["entries": []]]).write(to: metadata)
            XCTAssertThrowsError(try world.height(world.level(type: .string("minecraft:overworld"), enabled: ["vanilla", "file/height"]))) { error in
                XCTAssertTrue(error.localizedDescription.contains("overlays and filters"))
                XCTAssertTrue(error.localizedDescription.contains("file/height"))
            }
            XCTAssertEqual(try world.height(world.level(type: .string("minecraft:overworld"), enabled: ["vanilla"])), .overworld)
        }
    }

    func testInvalidResourceNamesAndPackSelectionAreRejected() throws {
        let world = try HeightWorld()
        defer { world.remove() }
        for id in ["test:../escape", "test:/absolute", "test:folder//tall", ":tall", "test:tall:extra", "TEST:tall"] {
            XCTAssertThrowsError(try world.height(world.level(type: .string(id), enabled: ["vanilla"])))
        }
        for name in ["file/../escape", "file/..", "file/", "file/path\\escape"] {
            XCTAssertThrowsError(try world.height(world.level(type: .string("minecraft:overworld"), enabled: ["vanilla", name])))
        }
        XCTAssertThrowsError(try world.height(world.level(type: .list(type: 8, []), enabled: nil)))
        XCTAssertThrowsError(try world.height(world.level(type: .string("minecraft:overworld"), enabled: Array(repeating: "vanilla", count: 129))))
        let level = NBT.compound(["Data": .compound(["DataPacks": .compound(["Enabled": .int(1)])])])
        XCTAssertThrowsError(try world.height(level))
    }

    func testOpeningPublishesTheActualHeightAndDoesNotHideAnInvalidActivePack() throws {
        let world = try HeightWorld()
        defer { world.remove() }
        try FileManager.default.createDirectory(at: world.root.appendingPathComponent("region"), withIntermediateDirectories: true)
        try world.pack("height", minimum: -128, height: 768)
        let level = world.level(type: .string("minecraft:overworld"), enabled: ["vanilla", "file/height"])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.root.appendingPathComponent("level.dat"))

        let opening = try DocumentOpening(world.root, region: nil, paletteIndex: 0)
        XCTAssertEqual(opening.height, WorldHeight(minimum: -128, height: 768))
        try Data("invalid JSON".utf8).write(to: world.packFile("height", id: "minecraft:overworld"))
        XCTAssertThrowsError(try DocumentOpening(world.root, region: nil, paletteIndex: 0)) { error in
            XCTAssertTrue(error.localizedDescription.contains("file/height"))
        }
    }

    func testHistoricalDimensionHeightDoesNotEnableUnsupportedColumnCreation() throws {
        let world = try HeightWorld()
        defer { world.remove() }
        for (version, height) in [(2730, WorldHeight(minimum: 0, height: 256)), (3956, .overworld)] {
            let level = NBT.compound(["Data": .compound(["DataVersion": .int(Int32(version))])])
            try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.root.appendingPathComponent("level.dat"))
            XCTAssertEqual(try AnvilReader(world: world.root).dimensionInfo().height, height)
            XCTAssertThrowsError(try AnvilReader(world: world.root).growthVersion())
        }
        var level = world.level(type: .compound(["min_y": .int(-128), "height": .int(768)]), enabled: nil)
        level = try NBTPath("Data.DataVersion").replacing(in: level, with: .int(2730))
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.root.appendingPathComponent("level.dat"))
        XCTAssertEqual(try AnvilReader(world: world.root).dimensionInfo().height, WorldHeight(minimum: -128, height: 768))
        XCTAssertThrowsError(try AnvilReader(world: world.root).growthVersion())
    }

    func testTallOverworldCreationSaveAndSessionUndoRedoKeepHeightAndPackBytes() async throws {
        let world = try HeightWorld()
        defer { world.remove() }
        try world.pack("height", minimum: -128, height: 768)
        let level = world.level(type: .string("minecraft:overworld"), enabled: ["vanilla", "file/height"])
        let metadata = try Deflater.encode(NBTWriter.encode(level), gzip: true)
        try metadata.write(to: world.root.appendingPathComponent("level.dat"))
        let packFile = world.packFile("height", id: "minecraft:overworld")
        let packBytes = try Data(contentsOf: packFile)
        let document = try await world.document()
        let point = BlockPosition(x: 1, y: 500, z: 1)
        let selection = BlockSelection(point, point)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        _ = try await document.createColumns(selection, id: UUID())
        _ = try await document.fill(selection, with: stone, id: UUID())
        let outside = BlockPosition(x: 17, y: 640, z: 1)
        do {
            _ = try await document.createColumns(BlockSelection(outside, outside), id: UUID())
            XCTFail("Created a column outside dimension height")
        } catch {}
        _ = try await document.save()
        let column = try XCTUnwrap(AnvilReader(world: world.root).read(point.column))
        XCTAssertEqual(Set(column.sections.keys), Set(-8..<40))
        XCTAssertEqual(column.sections[31]?.state(1, 4, 1), stone)
        XCTAssertNil(try AnvilReader(world: world.root).read(outside.column))
        let reopened = try await world.document()
        let fresh = await reopened.status()
        XCTAssertFalse(fresh.canUndo)
        XCTAssertFalse(fresh.canRedo)
        _ = try await document.undo(id: UUID())
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertNil(try AnvilReader(world: world.root).read(point.column))
        _ = try await document.redo(id: UUID())
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: world.root).read(point.column)?.sections[31]?.state(1, 4, 1), stone)
        XCTAssertEqual(try Data(contentsOf: world.root.appendingPathComponent("level.dat")), metadata)
        XCTAssertEqual(try Data(contentsOf: packFile), packBytes)
    }
}

private struct HeightWorld {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-height-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("level.dat"))
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    func level(type: NBT, enabled: [String]?) -> NBT {
        var data: [String: NBT] = [
            "DataVersion": .int(3955),
            "WorldGenSettings": .compound([
                "dimensions": .compound([
                    "minecraft:overworld": .compound(["type": type])
                ])
            ]),
        ]
        if let enabled { data["DataPacks"] = .compound(["Enabled": .list(type: 8, enabled.map(NBT.string))]) }
        return .compound(["Data": .compound(data)])
    }

    func pack(_ name: String, minimum: Int, height: Int, id: String = "minecraft:overworld") throws {
        let file = packFile(name, id: id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["min_y": minimum, "height": height]).write(to: file)
    }

    func packFile(_ name: String, id: String) -> URL {
        let path = "data/" + id.replacingOccurrences(of: ":", with: "/dimension_type/") + ".json"
        return root.appendingPathComponent("datapacks/\(name)/\(path)")
    }

    func height(_ level: NBT) throws -> WorldHeight { try WorldHeight.read(WorldDirectory(root), level: level) }

    func document() async throws -> WorldDocument {
        let root = root
        let store = WorldStore(world: root)
        let document = WorldDocument(
            world: root,
            persistence: DocumentPersistence.world(root), sourcesChanged: { await store.refresh($0, affected: $1) }
        ) { try await store.documentSource($0) }
        return document
    }
}
