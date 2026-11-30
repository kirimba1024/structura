import DataEditing
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class PlayerPositionTypeBugTests: XCTestCase {
    func testIntegerPositionInputCannotSaveCoordinatesThatMinecraftReadsAsZero() async throws {
        for nested in [false, true] { try await check(kind: "int", nested: nested, position: .list(type: 3, [.int(100), .int(70), .int(200)])) }
    }

    func testFloatPositionInputCannotSaveCoordinatesThatMinecraftReadsAsZero() async throws {
        for nested in [false, true] { try await check(kind: "float", nested: nested, position: .list(type: 5, [.float(100), .float(70), .float(200)])) }
    }

    func testDoublePositionInputSurvivesTheSameRealSave() async throws {
        for nested in [false, true] { try await check(kind: "double", nested: nested, position: Self.destination) }
    }

    private static let destination: NBT = .list(type: 6, [.double(100), .double(70), .double(200)])

    private func check(kind: String, nested: Bool, position: NBT) async throws {
        let fixture = try PositionTypeProfile(nested: nested)
        defer { fixture.remove() }
        let session = PlayerSession()
        session.world = fixture.world
        let loaded = await session.reload()
        XCTAssertTrue(loaded, session.status)
        let player = try XCTUnwrap(session.selected)
        XCTAssertEqual(player.position, SIMD3(8.25, 70.5, -9.75))
        XCTAssertEqual(player.dataVersion, 3955)
        let before = try Data(contentsOf: fixture.file)
        let changed = try NBTPath("Pos").replacing(in: player.player, with: position)
        let text = try SNBT.encode(changed)
        session.text = text
        let accepted = await session.save()
        let label = kind + (nested ? "-nested" : "-flat")
        if kind != "double" {
            XCTAssertFalse(accepted, session.status)
            XCTAssertTrue(session.status.contains("Player Pos must contain three Double values"))
            XCTAssertEqual(try Data(contentsOf: fixture.file), before)
            XCTAssertEqual(session.text, text)
            XCTAssertEqual(session.acceptedData(for: player.id)?.player.player, player.player)
            XCTAssertTrue(session.hasUnacceptedInput)
            XCTAssertFalse(session.hasUnsavedChanges)
            XCTAssertTrue(session.savedFiles.isEmpty)
            try emit(fixture.file, name: label)
            return
        }
        XCTAssertTrue(accepted, session.status)
        XCTAssertFalse(session.hasUnsavedChanges, session.status)
        XCTAssertEqual(session.savedFiles.count, 1)
        let saved = try XCTUnwrap(PlayerStorage.list(fixture.world).first)
        XCTAssertEqual(saved.file.resolvingSymlinksInPath(), fixture.file.resolvingSymlinksInPath())
        XCTAssertEqual(saved.nested, nested)
        XCTAssertEqual(saved.dataVersion, 3955)
        XCTAssertEqual(saved.position, SIMD3(100, 70, 200))
        XCTAssertEqual(saved.player["Foreign"], fixture.player["Foreign"])
        XCTAssertEqual(saved.player["Inventory"], fixture.player["Inventory"])
        XCTAssertEqual(saved.player["Rotation"], fixture.player["Rotation"])
        XCTAssertEqual(saved.player["Motion"], fixture.player["Motion"])
        XCTAssertEqual(saved.player["UUID"], fixture.player["UUID"])
        try emit(fixture.file, name: label)
        let elementType = saved.player["Pos"]?.items.first?.tag
        print(
            "PLAYER_POSITION_TYPE case=\(label) saved=true dirty=\(session.hasUnsavedChanges) app_position=\(String(describing: saved.position)) element_type=\(String(describing: elementType))"
        )
        XCTAssertEqual(saved.player["Pos"], Self.destination, "A successful save must keep the intended coordinates readable by Minecraft's Double Pos list")
    }

    func testInvalidNativePositionIsNotAdvertisedAsReadableCoordinates() throws {
        let fixture = try PositionTypeProfile(nested: false)
        defer { fixture.remove() }
        let source = try XCTUnwrap(PlayerStorage.list(fixture.world).first)
        guard case .compound(var fields) = source.player else { return XCTFail("Missing player data") }
        for position: NBT in [.list(type: 3, [.int(1), .int(2), .int(3)]), .list(type: 5, [.float(1), .float(2), .float(3)]), .ints([1, 2, 3])] {
            fields["Pos"] = position
            XCTAssertNil(source.replacing(.compound(fields)).position)
        }
    }

    private func emit(_ file: URL, name: String) throws {
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_POSITION_TYPE_PROBE"] {
            try Inflater.decode(Data(contentsOf: file)).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".nbt"))
        }
    }
}

private struct PositionTypeProfile {
    let world: URL
    let file: URL
    let player: NBT

    init(nested: Bool) throws {
        world = try makeTestWorld()
        let id = "12345678-1234-1234-1234-123456789abc"
        file = nested ? world.appendingPathComponent("level.dat") : world.appendingPathComponent("playerdata/" + id + ".dat")
        player = .compound([
            "DataVersion": .int(3955), "Name": .string("Position type control"), "UUID": .ints(EntityIdentity(uuid: UUID(uuidString: id)!).words),
            "Pos": .list(type: 6, [.double(8.25), .double(70.5), .double(-9.75)]),
            "Rotation": .list(type: 5, [.float(0), .float(0)]), "Motion": .list(type: 6, [.double(0), .double(0), .double(0)]),
            "Dimension": .string("minecraft:overworld"), "Health": .float(20), "foodLevel": .int(20), "playerGameType": .int(0),
            "Inventory": .list(type: 10, [.compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(64)])]),
            "EnderItems": .list(type: 10, []),
            "Foreign": .compound(["Pos": .list(type: 3, [.int(100), .int(70), .int(200)]), "exact": .long(9_007_199_254_740_993), "empty": .list(type: 4, [])]),
        ])
        do {
            var data = NBTCompound([
                "DataVersion": .int(3955), "LevelName": .string("Position type fixture"),
                "Version": .compound(["Id": .int(3955), "Name": .string("1.21.1"), "Snapshot": .byte(0)]),
                "DataPacks": .compound(["Enabled": .list(type: 8, [.string("vanilla")]), "Disabled": .list(type: 8, [])]),
                "WorldGenSettings": .compound([
                    "seed": .long(0),
                    "dimensions": .compound([
                        "minecraft:overworld": .compound([
                            "type": .string("minecraft:overworld"),
                            "generator": .compound([
                                "type": .string("minecraft:noise"), "settings": .string("minecraft:overworld"),
                                "biome_source": .compound(["type": .string("minecraft:multi_noise"), "preset": .string("minecraft:overworld")]),
                            ]),
                        ])
                    ]),
                ]),
            ])
            if nested { data["Player"] = player }
            let level: NBT = .compound(["Data": .compound(data)])
            try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
            if !nested {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Deflater.encode(NBTWriter.encode(player), gzip: true).write(to: file)
            }
        } catch {
            try? FileManager.default.removeItem(at: world)
            throw error
        }
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}
