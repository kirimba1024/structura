import XCTest
@testable import Structura

final class NBTEditingTests: XCTestCase {
    func testSNBTPreservesAllNumericAndArrayTypesAndUnicode() throws {
        let value: NBT = .compound([
            "byte":.byte(-128),"short":.short(32767),"int":.int(-42),"long":.long(Int64.min),
            "float":.float(0.125),"double":.double(-1.0e-20),"bytes":.bytes(Data([0,128,255])),
            "ints":.ints([Int32.min,0,Int32.max]),"longs":.longs([0,UInt64.max,UInt64(1)<<63]),
            "text":.string("Unicode 🐈 \"quoted\"\nline\t\u{0}"),"list":.list(type: 10,[.compound(["id":.string("minecraft:chest")])])])
        let encoded = try SNBT.encode(value)
        XCTAssertEqual(try SNBT.decode(encoded),value)
        let single = try SNBT.decode("{name:'hello',on:true,off:false,vector:[1.0f,2.0f,3.0f],text:\"\\uD83D\\uDC08\"}")
        XCTAssertEqual(single["text"],.string("🐈")); XCTAssertEqual(single["on"],.byte(1))
        XCTAssertEqual(single["vector"]?.tag,9)
    }

    func testSNBTRejectsAmbiguousOrTruncatedDataAndRetainsEmptyListTypes() throws {
        for text in ["{x:1,x:2}","{x:[1,2b]}","{x:[B;128b]}","{x:9223372036854775808L}","{x:'unfinished}","{x:[I;1L]}","{} trailing"] {
            XCTAssertThrowsError(try SNBT.decode(text),text)
        }
        let previous: NBT = .compound(["Items":.list(type: 10,[]),"nested":.compound(["values":.list(type: 4,[])])])
        let parsed = try SNBT.decode("{Items:[],nested:{values:[]}}")
        XCTAssertEqual(parsed.preservingEmptyListTypes(from: previous),previous)
    }

    func testSNBTStructureSaveAndReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("source.snbt"),copy = directory.appendingPathComponent("copy.snbt")
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,1),palette: [BlockState.air],indices: [0,BlockClipboard.omitted],objects: [])
        try StructureFormat.write(value,to: file)
        let source = try StructureSource(file: file)
        let alias = directory.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias,withDestinationURL: directory)
        XCTAssertThrowsError(try source.saveCopy(source.clipboard,to: alias.appendingPathComponent("source.snbt")))
        try source.saveCopy(source.clipboard,to: copy)
        let result = try StructureFormat.read(copy)
        XCTAssertEqual(result.indices,value.indices); XCTAssertEqual(result.dataVersion,value.dataVersion)
    }

    @MainActor func testInspectorNBTApplyUndoAndStaleInspection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let position = BlockPosition(x: 1,y: 1,z: 1),address = position.column
        let chest = BlockState(name: "minecraft:chest",properties: ["facing":"north","type":"single"])
        let object = BlockEntity(position: position,data: .compound(["id":.string("minecraft:chest"),"Items":.list(type: 10,[]),"CustomName":.string("Original")])).moved(to: position)
        let column = ChunkColumn(address: address,dataVersion: 3955,sections: [0:SectionPage(y: 0,palette: [chest],indices: [UInt16](repeating: 0,count: 4096))],sourceBytes: 0,fingerprint: 0,blockEntities: [object])
        let document = WorldDocument(world: directory,draft: DocumentDraft(world: directory,directory: directory)) { target in target == address ? DocumentSource(column: column,digest: Data([1])) : nil }
        try await document.restore()
        let editing = EditingSession(document: document) { _ in }
        editing.setCorner(position,second: false)
        editing.inspectBlock(); await editing.waitForAction()
        XCTAssertTrue(editing.objectModel.inspectedObject)
        editing.objectModel.objectNBT = editing.objectModel.objectNBT.replacingOccurrences(of: "Original",with: "Changed")
        editing.proposeNBT(); await editing.waitForAction()
        XCTAssertEqual(editing.preview?.label,"Edit NBT")
        editing.apply(); await editing.waitForAction()
        let updated = try await document.column(address)
        XCTAssertEqual(updated?.blockEntities.first?.data["CustomName"],.string("Changed"))
        XCTAssertEqual(updated?.blockEntities.first?.data["Items"],.list(type: 10,[]))
        editing.undo(); await editing.waitForAction()
        let undone = try await document.column(address); XCTAssertEqual(undone?.blockEntities,[object])
        editing.proposeNBT(); await editing.waitForAction()
        XCTAssertNil(editing.preview); XCTAssertTrue(editing.statusModel.message.contains("inspect the block again"))
        editing.inspectBlock(); await editing.waitForAction()
        editing.proposeNBT(remove: true); await editing.waitForAction()
        editing.apply(); await editing.waitForAction()
        let cleared = try await document.column(address); XCTAssertTrue(cleared!.blockEntities.isEmpty)
        editing.undo(); await editing.waitForAction()
        let restored = try await document.column(address); XCTAssertEqual(restored?.blockEntities,[object])
    }
}
