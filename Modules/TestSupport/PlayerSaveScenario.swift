import Document
import Formats
import WorldFiles
import WorldModel
import XCTest

@testable import WorldModel

package struct PlayerSaveScenario: Sendable {
    package let world: URL
    package let file: URL
    package let draft: URL
    package let player: PlayerData
    package let original: Data
    package let updated: NBT
    package let expectedRoot: NBT

    package init(nested: Bool, rich: Bool = false) throws {
        world = try makeTestWorld()
        draft = (world.appendingPathComponent("draft")).appendingPathComponent("unused-draft.json")
        let identity = "12345678-1234-1234-1234-123456789abc"
        let inventory: NBT = .compound([
            "id": .string("minecraft:stone"), "count": .int(7), "Slot": .byte(3),
            "components": .compound(["mod:custom": .long(123)]),
        ])
        let ender: NBT = .compound(["id": .string("minecraft:diamond"), "count": .int(11), "Slot": .byte(4)])
        var fields: [String: NBT] = [
            "Name": .string("Alex"), "Pos": .list(type: 6, [.double(8.25), .double(70.5), .double(-9.75)]),
            "Dimension": .string("minecraft:overworld"), "CustomPlayer": .long(42),
            "Inventory": .list(type: 10, [inventory]), "EnderItems": .list(type: 10, [ender]),
        ]
        if rich {
            let foreign: NBT = .compound([
                "exact": .long(9_007_199_254_740_993), "name": .string("Player α 🐈"),
                "bytes": .bytes(Data([0, 128, 255])), "ints": .ints([Int32.min, 17, Int32.max]),
                "longs": .longs([0, UInt64.max]), "empty": .list(type: 4, []),
            ])
            fields["Rotation"] = .list(type: 5, [.float(29.5), .float(-17.25)])
            fields["Health"] = .float(17.5)
            fields["foodLevel"] = .int(12)
            fields["SelectedItemSlot"] = .int(3)
            fields["Foreign"] = foreign
            fields["Inventory"] = .list(
                type: 10,
                [
                    inventory,
                    .compound([
                        "Slot": .byte(103), "id": .string("minecraft:iron_helmet"), "count": .int(1),
                        "components": .compound(["mod:foreign": foreign]),
                    ]),
                    .compound([
                        "Slot": .byte(-106), "id": .string("minecraft:shield"), "count": .int(1),
                        "components": .compound(["mod:offhand": .short(321)]),
                    ]),
                ])
        }
        let data = NBT.compound(fields)
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Keep me")]), "CustomRoot": .long(99)])
        let root: NBT =
            nested
            ? .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Keep me"), "Player": data]), "CustomRoot": .long(99)])
            : .compound(["DataVersion": .int(3955)].merging(fields) { _, new in new })
        file = nested ? world.appendingPathComponent("level.dat") : world.appendingPathComponent("playerdata/" + identity + ".dat")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !nested { try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat")) }
        original = try Deflater.encode(NBTWriter.encode(root), gzip: true)
        try original.write(to: file)
        player = try XCTUnwrap(PlayerStorage.list(world).first)
        XCTAssertEqual(player.file.resolvingSymlinksInPath(), file.resolvingSymlinksInPath())
        XCTAssertEqual(player.nested, nested)
        updated = try InventoryEditing.update(player.player, slot: 3, item: "minecraft:diamond", count: 12, dataVersion: 3955, key: "Inventory")
        expectedRoot = nested ? try NBTPath(components: [.key("Data"), .key("Player")]).replacing(in: root, with: updated) : updated
    }

    package func save() throws { try PlayerStorage.save(player, updated) }

    package func verify() throws {
        var reader = NBTReader(try Inflater.decode(Data(contentsOf: file)))
        XCTAssertEqual(try reader.read(), expectedRoot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.appendingPathComponent("draft").path))
        let lease = try SaveLease(document: world, isWorld: true)
        lease.release()
    }

    package func remove() { try? FileManager.default.removeItem(at: world) }
}
