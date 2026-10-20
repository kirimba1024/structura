import TestSupport
import Voxel
import Meshing
import MapsCore
import WorldModel
import Formats
import Document
@testable import WorldModel
import XCTest

final class EntityCreationTests: XCTestCase {
    func testAttachedTemplatesKeepTheirPositionInsideTheClipboardCell() throws {
        for version in [3955,4325] { for id in ["minecraft:painting","minecraft:item_frame","minecraft:glow_item_frame","minecraft:leash_knot"] {
            let template = try IndividualTemplate.create(kind: .entity,identifier: id,dataVersion: version)
            let value = try template.clipboard(),entity = try XCTUnwrap(value.entities?.first)
            XCTAssertEqual(try EntityTree.block(entity),.zero,id)
            XCTAssertEqual(try ObjectAnchors.ownPosition(in: entity,dataVersion: version),.zero,id)
            let columns = try ClipboardColumns.build(value)
            XCTAssertEqual(columns.values.flatMap(\.entities).first?.data,entity,id)
        } }
    }

    func testItemsUseDocumentVersionAndKeepCustomStackData() throws {
        let creation = EntityCreation(kind: .item,identifier: "mod:gem",count: 32,nbt: #"{CustomRoot:42L,Item:{components:{"mod:data":{value:7}},id:"wrong",Count:1b,Slot:4b}}"#)
        for version in [3700,3955] {
            let node = try creation.build(at: SIMD3(-2.5,64,3.5),dataVersion: version)
            XCTAssertEqual(node["id"],.string("minecraft:item"))
            XCTAssertEqual(node["CustomRoot"],.long(42))
            XCTAssertEqual(node["Item"]?["id"],.string("mod:gem"))
            XCTAssertEqual(node["Item"]?[version >= 3837 ? "count" : "Count"],version >= 3837 ? .int(32) : .byte(32))
            XCTAssertNil(node["Item"]?[version >= 3837 ? "Count" : "count"])
            XCTAssertNil(node["Item"]?["Slot"])
            XCTAssertEqual(node["Item"]?["components"]?["mod:data"]?["value"],.int(7))
            XCTAssertEqual(try EntityTree.position(node),SIMD3(-2.5,64,3.5))
            XCTAssertNotNil(EntityIdentity(node))
        }
    }

    func testCustomEntityAndPassengersGetFreshIdentities() throws {
        let template = #"{UUID:[I;1,2,3,4],Custom:7L,Passengers:[{id:"minecraft:pig",UUID:[I;5,6,7,8],Pos:[0d,0d,0d]}]}"#
        let creation = EntityCreation(kind: .entity,identifier: "mod:creature",nbt: template)
        let first = try creation.build(at: SIMD3(0.5,1,0.5),dataVersion: 3955)
        let second = try creation.build(at: SIMD3(0.5,1,0.5),dataVersion: 3955)
        XCTAssertEqual(first["id"],.string("mod:creature"))
        XCTAssertEqual(first["Custom"],.long(7))
        XCTAssertNotEqual(first["UUID"],second["UUID"])
        XCTAssertNotEqual(first["Passengers"]?.items.first?["UUID"],second["Passengers"]?.items.first?["UUID"])
        XCTAssertNotNil(EntityIdentity.indexed([first,second]))
    }

    func testPlayersInvalidPositionsAndInvalidItemCountsAreRejected() {
        XCTAssertThrowsError(try EntityCreation(identifier: "minecraft:player").build(at: .zero,dataVersion: 3955))
        XCTAssertThrowsError(try EntityCreation().build(at: SIMD3(Double.infinity,0,0),dataVersion: 3955))
        XCTAssertThrowsError(try EntityCreation(kind: .item,identifier: "minecraft:stone",count: 0).build(at: .zero,dataVersion: 3955))
        XCTAssertThrowsError(try EntityCreation(nbt: "[]").build(at: .zero,dataVersion: 3955))
    }

    func testPlacementReportsTheInstalledRootIdentityAcrossUndoRedo() async throws {
        let node = try EntityCreation(identifier: "minecraft:cow",nbt: "{Custom:7L}").build(at: SIMD3(0.25,0,0.5),dataVersion: 3955)
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [.air],indices: [BlockClipboard.omitted],objects: [],entities: [node])
        let point = BlockPosition(x: 20,y: 1,z: 2)
        let source = DocumentSource(column: ChunkColumn(address: point.column,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0),digest: Data([1]))
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/"+UUID().uuidString)) { _ in source }
        let edit = RegionEdit(selection: BlockSelection(point,point),state: .air,clipboard: clipboard,changesBlocks: false)
        let change = try await document.edit([edit],label: "Paste",id: UUID())
        let identity = try XCTUnwrap(change.placedEntityID)
        let installed = try XCTUnwrap(change.view.entities[point.column]?.first)
        XCTAssertNotEqual(identity,EntityIdentity(node))
        XCTAssertEqual(EntityIdentity(installed.data),identity)
        XCTAssertEqual(installed.position,point.vector+SIMD3(0.25,0,0.5))
        XCTAssertEqual(installed.data["Custom"],.long(7))
        let undone = try await document.undo(id: UUID())
        XCTAssertNil(undone.placedEntityID)
        let restored = try await document.redo(id: UUID())
        XCTAssertEqual(restored.view.entities[point.column]?.first,installed)
    }
}
