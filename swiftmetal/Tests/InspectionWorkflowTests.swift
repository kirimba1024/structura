import XCTest
@testable import Structura

final class InspectionWorkflowTests: XCTestCase {
    func testUnderwaterPlantAndFishArePickedThroughWaterButNotThroughStone() async throws {
        let address = ColumnAddress(x: 0,z: 0)
        let states = [BlockFill.air,BlockState(name: "minecraft:water",properties: [:]),BlockState(name: "minecraft:kelp",properties: [:]),BlockState(name: "minecraft:stone",properties: [:])]
        var indices = [UInt16](repeating: 0,count: 4096)
        for x in 0..<8 { indices[x+4*16+3*256] = 1 }
        indices[6+4*16+3*256] = 2
        let fish = try WorldEntity.read(.list(type: 10,[.compound(["id":.string("minecraft:salmon"),"Pos":.list(type: 6,[.double(4.5),.double(3),.double(4.5)]),"UUID":.ints([1,2,3,4])])]))[0]
        let column = ChunkColumn(address: address,dataVersion: 3955,sections: [0: SectionPage(y: 0,palette: states,indices: indices)],sourceBytes: 0,fingerprint: 0)
        let ray = BlockRay(origin: SIMD3(0.5,3.2,4.5),direction: SIMD3(1,0,0))
        let plant = try await ray.hit { $0 == address ? column : nil }
        XCTAssertEqual(plant?.position,BlockPosition(x: 6,y: 3,z: 4))
        var withFish = column; withFish.entities = [fish]
        let populated = withFish
        let target = try await ray.target { $0 == address ? populated : nil }
        guard case .entity(let picked) = target else { return XCTFail("Water must not intercept the fish") }
        XCTAssertEqual(picked,fish)
        indices[2+4*16+3*256] = 3
        let blocked = ChunkColumn(address: address,dataVersion: 3955,sections: [0: SectionPage(y: 0,palette: states,indices: indices)],sourceBytes: 0,fingerprint: 0,entities: [fish])
        let behind = try await ray.target { $0 == address ? blocked : nil }
        guard case .block(let hit) = behind else { return XCTFail("Stone must occlude the fish") }
        XCTAssertEqual(hit.position.x,2)
    }

    func testInventoryEditingPreservesItemComponentsAndUnknownContainerFields() throws {
        let components = NBT.compound(["minecraft:custom_name":.string("Treasure"),"minecraft:damage":.int(3)])
        let root = NBT.compound(["id":.string("minecraft:chest"),"keepPacked":.byte(0),"CustomField":.long(123),"Items":.list(type: 10,[.compound(["Slot":.byte(2),"id":.string("minecraft:diamond_sword"),"count":.int(1),"components":components])])])
        let updated = try InventoryEditing.update(root,slot: 2,item: "minecraft:diamond_sword",count: 4,dataVersion: 3955)
        XCTAssertEqual(updated["CustomField"],root["CustomField"])
        let item = try InventoryEditing.items(updated)[0]
        XCTAssertEqual(item["components"],components)
        XCTAssertEqual(item["count"],.int(4))
        let emptied = try InventoryEditing.update(updated,slot: 2,item: "minecraft:diamond_sword",count: 0,dataVersion: 3955)
        XCTAssertTrue(try InventoryEditing.items(emptied).isEmpty)
        XCTAssertTrue(InventoryEditing.containsInventory(root))
        XCTAssertFalse(InventoryEditing.containsInventory(.compound(["id":.string("minecraft:sculk_sensor")])))
    }

    @MainActor func testRepeatedEscapeAlwaysOffersQuitAndContinueReturnsToFlight() throws {
        let session = EditorSession(options: try LaunchOptions([]))
        session.input.active = true; session.input.prefersLook = false
        XCTAssertFalse(session.input.escape(at: 10))
        session.startLooking()
        XCTAssertTrue(session.input.prefersLook)
        XCTAssertTrue(session.input.escape(at: 10.2))
        session.requestExit()
        XCTAssertEqual(session.sheet,.exit)
        XCTAssertFalse(session.input.active)
        XCTAssertFalse(session.exitConfirmed)
        session.continueEditing()
        XCTAssertNil(session.sheet)
        XCTAssertTrue(session.input.prefersLook)
        XCTAssertNil(session.input.lastEscape)
    }

    func testAllCatalogSpatialStatesRoundTripThroughTurnsAndMirrors() throws {
        let catalog = try BlockCatalog.shared.get()
        for (id,definition) in catalog.blocks {
            for (key,values) in definition.properties where SpatialProperty(rawValue: key) != nil || BlockDirection(rawValue: key) != nil {
                for value in values {
                    var properties = definition.defaults; properties[key] = value
                    let original = BlockState(name: id,properties: properties)
                    var rotated = original
                    for _ in 0..<4 { rotated = try BlockTransform(axis: .y,mirror: false).state(rotated) }
                    XCTAssertEqual(rotated,original,id)
                    for axis in [BlockAxis.x,.z] {
                        let transform = BlockTransform(axis: axis,mirror: true)
                        XCTAssertEqual(try transform.state(transform.state(original)),original,id)
                    }
                }
            }
        }
    }

    func testStampBatchChangesOnlyAfterApplyAndUndoReversesTheWholeBatch() async throws {
        try await StampFixture.verify()
    }

    @MainActor func testPlayerGoToAndInventorySavePreserveUnknownPlayerAndWorldData() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let player = NBT.compound(["Pos":.list(type: 6,[.double(10),.double(70),.double(-20)]),"Dimension":.string("minecraft:overworld"),"CustomPlayer":.long(42),"Inventory":.list(type: 10,[])])
        let root = NBT.compound(["Data":.compound(["Player":player,"DataVersion":.int(3955),"LevelName":.string("Keep me")]),"CustomRoot":.long(99)])
        let file = world.appendingPathComponent("level.dat")
        try Deflater.encode(NBTWriter.encode(root),gzip: true).write(to: file)
        let saved = try XCTUnwrap(PlayerData.list(world).first)
        let session = EditorSession(options: try LaunchOptions(["--no-cache","--drafts",world.appendingPathComponent("editor-draft").path]))
        session.open(world)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing,session.details)
        session.goToPlayer(saved)
        let target = SIMD3<Double>(10,70.9,-20)
        let displacement = target-session.camera.position
        let distance = sqrt(displacement.x*displacement.x+displacement.y*displacement.y+displacement.z*displacement.z)
        XCTAssertGreaterThan(distance,4)
        XCTAssertLessThan(distance,12)
        let facing = SIMD3<Double>(session.camera.forward)
        XCTAssertGreaterThan((displacement.x*facing.x+displacement.y*facing.y+displacement.z*facing.z)/distance,0.99)
        XCTAssertTrue(session.input.prefersLook)
        await session.shutdown()
        let updated = try InventoryEditing.update(saved.player,slot: 0,item: "minecraft:diamond",count: 12,dataVersion: 3955,key: "Inventory")
        try saved.save(updated,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft")))
        let reopened = try XCTUnwrap(PlayerData.list(world).first)
        XCTAssertEqual(reopened.root["CustomRoot"],.long(99))
        XCTAssertEqual(reopened.root["Data"]?["LevelName"],.string("Keep me"))
        XCTAssertEqual(reopened.player["CustomPlayer"],.long(42))
        XCTAssertEqual(try InventoryEditing.items(reopened.player,key: "Inventory").first?["count"],.int(12))
        XCTAssertThrowsError(try saved.save(updated,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))))
    }
}

@MainActor private final class StampFixture {
    let world: URL
    let document: WorldDocument
    let editing: EditingSession
    let glass = BlockState(name: "minecraft:glass",properties: [:])
    let first = BlockPosition(x: 2,y: 20,z: 2)
    let second = BlockPosition(x: 8,y: 20,z: 8)

    init() throws {
        world = try makeTestWorld()
        let store = WorldStore(world: world)
        document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        editing = EditingSession(document: document) { _ in }
    }

    static func verify() async throws {
        let fixture = try StampFixture()
        defer { try? FileManager.default.removeItem(at: fixture.world) }
        try await fixture.document.restore()
        try fixture.prepare()
        let pending = await fixture.identifiers()
        XCTAssertTrue(pending.allSatisfy { $0 == "minecraft:air" })
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        let accepted = await fixture.identifiers()
        XCTAssertEqual(accepted.first,fixture.glass.identifier)
        XCTAssertEqual(accepted.last,fixture.glass.identifier)
        XCTAssertTrue(fixture.editing.followsCursor)
        XCTAssertEqual(fixture.editing.preview?.placementOrigins,[])
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let reversed = await fixture.identifiers()
        XCTAssertEqual(reversed,pending)
        await fixture.editing.finish()
    }

    func prepare() throws {
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(1,1,1),palette: [glass],indices: [0],objects: [])
        var proposal = FillPreview(selection: clipboard.selection(at: first),state: BlockFill.air,clipboard: clipboard)
        proposal.placementOrigins = []
        editing.keepPlacing = true
        editing.acceptProposal(proposal)
        try editing.appendStamp(at: first)
        try editing.appendStamp(at: second)
    }

    func identifiers() async -> [String] {
        let view = await document.snapshot()
        let base = ChunkColumn(address: first.column,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0)
        let column = view.column(base)
        return (first.z...second.z).flatMap { z in
            (first.x...second.x).map { x in
                (column.sections[first.section]?.state(x & 15,first.y & 15,z & 15) ?? BlockFill.air).identifier
            }
        }
    }
}
