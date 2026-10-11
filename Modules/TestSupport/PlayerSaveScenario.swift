import WorldModel
import Formats
import Document
import WorldFiles
@testable import WorldModel
import XCTest

package struct PlayerSaveScenario: Sendable {
    package let world: URL
    package let file: URL
    package let draft: URL
    package let player: PlayerData
    package let original: Data
    package let updated: NBT
    package let expectedRoot: NBT

    package init(nested: Bool) throws {
        world = try makeTestWorld()
        draft = (world.appendingPathComponent("draft")).appendingPathComponent("unused-draft.json")
        let identity = "12345678-1234-1234-1234-123456789abc"
        let inventory: NBT = .compound(["id":.string("minecraft:stone"),"count":.int(7),"Slot":.byte(3),
            "components":.compound(["mod:custom":.long(123)])])
        let ender: NBT = .compound(["id":.string("minecraft:diamond"),"count":.int(11),"Slot":.byte(4)])
        let fields: [String:NBT] = ["Name":.string("Alex"),"Pos":.list(type: 6,[.double(8.25),.double(70.5),.double(-9.75)]),
            "Dimension":.string("minecraft:overworld"),"CustomPlayer":.long(42),
            "Inventory":.list(type: 10,[inventory]),"EnderItems":.list(type: 10,[ender])]
        let data = NBT.compound(fields)
        let metadata: NBT = .compound(["Data":.compound(["DataVersion":.int(3955),"LevelName":.string("Keep me")]),"CustomRoot":.long(99)])
        let root: NBT = nested
            ? .compound(["Data":.compound(["DataVersion":.int(3955),"LevelName":.string("Keep me"),"Player":data]),"CustomRoot":.long(99)])
            : .compound(["DataVersion":.int(3955)].merging(fields) { _,new in new })
        file = nested ? world.appendingPathComponent("level.dat") : world.appendingPathComponent("playerdata/"+identity+".dat")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),withIntermediateDirectories: true)
        if !nested { try Deflater.encode(NBTWriter.encode(metadata),gzip: true).write(to: world.appendingPathComponent("level.dat")) }
        original = try Deflater.encode(NBTWriter.encode(root),gzip: true)
        try original.write(to: file)
        player = try XCTUnwrap(PlayerStorage.list(world).first)
        XCTAssertEqual(player.file.resolvingSymlinksInPath(),file.resolvingSymlinksInPath())
        XCTAssertEqual(player.nested,nested)
        updated = try InventoryEditing.update(player.player,slot: 3,item: "minecraft:diamond",count: 12,dataVersion: 3955,key: "Inventory")
        expectedRoot = nested ? try NBTPath(components: [.key("Data"),.key("Player")]).replacing(in: root,with: updated) : updated
    }

    package func save() throws { try PlayerStorage.save(player,updated) }

    package func verify() throws {
        var reader = NBTReader(try Inflater.decode(Data(contentsOf: file)))
        XCTAssertEqual(try reader.read(),expectedRoot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.appendingPathComponent("draft").path))
        let lease = try SaveLease(document: world,isWorld: true)
        lease.release()
    }

    package func remove() { try? FileManager.default.removeItem(at: world) }
}
