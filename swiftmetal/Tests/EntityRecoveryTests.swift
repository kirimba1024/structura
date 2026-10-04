import XCTest
@testable import Structura

final class EntityRecoveryTests: XCTestCase {
    private let a = ColumnAddress(x: 0,z: 0)
    private let b = ColumnAddress(x: 1,z: 0)

    private func pig(_ uuid: Int32,_ x: Double = 1,health: Float = 10,passengers: [NBT] = []) -> NBT {
        var fields: [String: NBT] = ["id":.string("minecraft:pig"),"UUID":.ints([1,2,3,uuid]),
            "Pos":.list(type: 6,[.double(x),.double(1),.double(1)]),"Health":.float(health)]
        if !passengers.isEmpty { fields["Passengers"] = .list(type: 10,passengers) }
        return .compound(fields)
    }

    private func entities(_ nodes: [NBT]) throws -> [WorldEntity] { try WorldEntity.read(.list(type: 10,nodes)) }

    private func column(_ address: ColumnAddress,_ nodes: [NBT]) throws -> ChunkColumn {
        ChunkColumn(address: address,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0,entities: try entities(nodes))
    }

    func testIndependentCreaturesAndTheirLaterChangesSurviveRecovery() throws {
        let changed = pig(1),other = pig(2,2,health: 20),later = pig(3,3)
        var conflicts = RecoveryConflicts()
        let patches = try EntityRecovery.patches(from: [a:entities([changed,pig(2,2)])],to: [a:entities([pig(2,2)])],
            over: [a:column(a,[changed,other])],choice: .requireAgreement,conflicts: &conflicts)
        let patch = try XCTUnwrap(patches[a])
        XCTAssertTrue(patch.scoped)
        XCTAssertEqual(try patch.applying(to: [changed,other,later]),[other,later])
        XCTAssertEqual(conflicts.total,0)
        XCTAssertThrowsError(try patch.applying(to: [pig(1,health: 30),other]))
    }

    func testPassengerChangesArePartOfTheRootConflict() throws {
        let original = pig(1,passengers: [pig(2)])
        let world = pig(1,passengers: [pig(2,health: 20)])
        var conflicts = RecoveryConflicts()
        XCTAssertThrowsError(try EntityRecovery.patches(from: [a:entities([original])],to: [a:[]],
            over: [a:column(a,[world])],choice: .requireAgreement,conflicts: &conflicts))
        let keep = try EntityRecovery.patches(from: [a:entities([original])],to: [a:[]],
            over: [a:column(a,[world])],choice: .keepWorld,conflicts: &conflicts)
        XCTAssertTrue(keep.isEmpty)
        let use = try EntityRecovery.patches(from: [a:entities([original])],to: [a:[]],
            over: [a:column(a,[world])],choice: .useDraft,conflicts: &conflicts)
        XCTAssertEqual(try XCTUnwrap(use[a]).applying(to: [world]),[])
    }

    func testMoveAcrossChunksIsMergedByUUIDAndAlreadyAppliedMoveIsSkipped() throws {
        let old = pig(1),moved = pig(1,17),other = pig(2,18,health: 20)
        var conflicts = RecoveryConflicts()
        let base = [a:try entities([old]),b:try entities([pig(2,18)])]
        let wanted = [a:[WorldEntity](),b:try entities([moved,pig(2,18)])]
        let patches = try EntityRecovery.patches(from: base,to: wanted,over: [a:column(a,[old]),b:column(b,[other])],
            choice: .requireAgreement,conflicts: &conflicts)
        XCTAssertEqual(try XCTUnwrap(patches[a]).applying(to: [old]),[])
        XCTAssertEqual(try XCTUnwrap(patches[b]).applying(to: [other]),[other,moved])
        let already = try EntityRecovery.patches(from: base,to: wanted,over: [a:column(a,[]),b:column(b,[other,moved])],
            choice: .requireAgreement,conflicts: &conflicts)
        XCTAssertTrue(already.isEmpty)
        XCTAssertThrowsError(try EntityRecovery.patches(from: base,to: wanted,over: [a:column(a,[]),b:column(b,[other])],
            choice: .requireAgreement,conflicts: &conflicts),"A creature moved outside the recovered chunks must not be duplicated")
    }

    func testMissingUUIDUsesConservativeWholeColumnComparison() throws {
        guard case .compound(var fields) = pig(1) else { return XCTFail("Invalid fixture") }
        fields["UUID"] = nil
        let unknown = NBT.compound(fields)
        var conflicts = RecoveryConflicts()
        let patches = try EntityRecovery.patches(from: [a:entities([unknown])],to: [a:[]],
            over: [a:column(a,[unknown])],choice: .requireAgreement,conflicts: &conflicts)
        XCTAssertFalse(try XCTUnwrap(patches[a]).scoped)
        XCTAssertThrowsError(try XCTUnwrap(patches[a]).applying(to: [unknown,pig(2)]))
    }

    func testRepeatedUUIDAndPassengerCollisionsCannotBeAppliedAsIndependentRoots() throws {
        XCTAssertNil(EntityIdentity.indexed([pig(1),pig(1)]))
        XCTAssertNil(EntityIdentity.indexed([pig(1,passengers: [pig(2)]),pig(2)]))
        let patch = EntityPatch(before: [],after: [pig(1,passengers: [pig(2)])],scoped: true)
        XCTAssertThrowsError(try patch.applying(to: [pig(2)]))
    }

    func testRecoveryEntityPatchProducesARedGhostWithTheSamePreparationAsApply() throws {
        let face: [[Float]] = [[0,0,0,0,0],[1,0,0,1,0],[1,1,0,1,1],[0,1,0,0,1]]
        let atlas = ObjectAtlas(width: 1,height: 1,pixels: [255,255,255,255],tiles: ["pig":AtlasTile(origin: .zero,size: SIMD2(repeating: 1))])
        let models = ObjectModels(glyphs: [:],atlas: atlas,fingerprint: Data(),version: "1.21.1",creatures: ["pig":CreatureModel(layer: "PIG",texture: "pig")],
            models: ["PIG":[face]],blocks: [:],bakedBlocks: [:],properties: [:])
        let materials = MaterialLibrary(textures: [],layers: [:],objects: models)
        let root = pig(1),other = pig(2,2)
        let box = BlockSelection(BlockPosition(x: 0,y: 0,z: 0),BlockPosition(x: 3,y: 3,z: 3))
        let edit = RegionEdit(selection: box,state: BlockFill.air,changesBlocks: false,
            entityPatch: EntityPatch(before: [root],after: [],scoped: true))
        let preview = try PreviewGeometry.build([edit],columns: [a:column(a,[root,other])],materials: materials)
        XCTAssertEqual(preview.changedCells,1)
        XCTAssertFalse(preview.vertices.isEmpty)
        XCTAssertTrue(preview.vertices.allSatisfy { $0.texture.w == 1 })
    }

    func testDraftEntityMetadataMustMatchItsTypedNBTBeforeRecovery() throws {
        let corrupt = WorldEntity(id: "minecraft:cow",position: SIMD3(1,1,1),yaw: 0,data: pig(1))
        let p = BlockPosition(x: 1,y: 1,z: 1)
        let command = DocumentCommand(label: "Remove pig",selection: BlockSelection(p,p),changedBlocks: 1,pages: [],
            entities: [EntityChange(column: a,before: nil,after: [],original: [corrupt])])
        var archive = DocumentArchive(world: "/world",sources: [a:Data([1])],commands: [command],cursor: 1)
        XCTAssertThrowsError(try WorldDocument.rebuild(&archive,world: "/world",initialBounds: nil)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Invalid draft entity metadata"))
        }
    }

    func testRecoveryPatchCannotChangeCreaturesOutsideItsPreviewBounds() throws {
        let root = pig(1),column = try column(a,[root]),p = BlockPosition(x: 0,y: 0,z: 0)
        let edit = RegionEdit(selection: BlockSelection(p,p),state: BlockFill.air,changesBlocks: false,
            entityPatch: EntityPatch(before: [root],after: [],scoped: true))
        XCTAssertThrowsError(try EditPreparation.column(column,view: DocumentView(),edits: [edit],placements: [[]]))
        XCTAssertThrowsError(try PreviewGeometry.build([edit],columns: [a:column],materials: MaterialLibrary(textures: [],layers: [:])))
    }
}
