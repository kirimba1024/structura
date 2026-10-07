import XCTest
@testable import Structura

struct PlayerSaveScenario: Sendable {
    let world: URL
    let file: URL
    let draft: DocumentDraft
    let player: PlayerData
    let original: Data
    let updated: NBT
    let expectedRoot: NBT

    init(nested: Bool) throws {
        world = try makeTestWorld()
        draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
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

    func save() throws { try PlayerStorage.save(player,updated,draft: draft) }

    func verify() throws {
        var reader = NBTReader(try Inflater.decode(Data(contentsOf: file)))
        XCTAssertEqual(try reader.read(),expectedRoot)
        let backups = draft.file.deletingLastPathComponent().appendingPathComponent("Backups")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: backups,includingPropertiesForKeys: nil))
        var originals = 0
        for case let candidate as URL in files where candidate.path.contains("/old/") && candidate.lastPathComponent == file.lastPathComponent {
            XCTAssertEqual(try Data(contentsOf: candidate),original)
            originals += 1
        }
        XCTAssertEqual(originals,1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
        let lease = try SaveLease(document: world,isWorld: true)
        lease.release()
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}
