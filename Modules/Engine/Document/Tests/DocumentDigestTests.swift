import Document
import WorldModel
import Foundation
import XCTest

final class DocumentDigestTests: XCTestCase {
    private let address = ColumnAddress(x: -1,z: 2)

    private func patch(_ y: Int,metadata: NBT? = nil) -> PagePatch {
        let state = BlockState(name: "example:stone",properties: ["variant":"blue"])
        let position = BlockPosition(x: -15,y: y*16+1,z: 33)
        return PagePatch(page: SectionPage(y: y,palette: [state],indices: [UInt16](repeating: 0,count: 4096)),removedObjects: [],
            addedObjects: metadata.map { [BlockEntity(position: position,data: .compound(["id":.string("example:container"),"Custom":$0]))] })
    }

    private func change(_ y: Int,after: PagePatch,before: PagePatch? = nil) -> PageChange {
        PageChange(address: PageAddress(column: address,y: y),before: before,after: after)
    }

    func testDigestDoesNotDependOnSectionInsertionOrderOrGrouping() throws {
        let changes = [-4,0,20].map { change($0,after: patch($0)) }
        var together = DocumentView(),separate = DocumentView()
        try together.apply(changes,forward: true)
        for entry in changes.reversed() { try separate.apply([entry],forward: true) }
        XCTAssertEqual(together.stateDigest,separate.stateDigest)
        XCTAssertEqual(together.key(Data([1,2,3]),at: address),separate.key(Data([1,2,3]),at: address))
        XCTAssertEqual(together.column(ChunkColumn(address: address,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0)).sections.count,3)
    }

    func testApplyUndoRedoRestoresDigestsAndInvalidatesOnlyAffectedNeighbors() throws {
        let first = change(-4,after: patch(-4,metadata: .long(42)))
        let second = change(20,after: patch(20))
        let input = Data([7]),far = ColumnAddress(x: 10,z: 10)
        var view = DocumentView()
        let empty = view.stateDigest
        try view.apply([first],forward: true)
        let before = view.stateDigest,key = view.key(input,at: address)
        let neighbor = view.key(input,at: address.neighbors[0])
        try view.apply([second],forward: true)
        let edited = view.stateDigest
        XCTAssertNotEqual(edited,before)
        XCTAssertNotEqual(view.key(input,at: address.neighbors[0]),neighbor)
        XCTAssertEqual(view.key(input,at: far),input)
        try view.apply([second],forward: false)
        XCTAssertEqual(view.stateDigest,before)
        XCTAssertEqual(view.key(input,at: address),key)
        try view.apply([second],forward: true)
        XCTAssertEqual(view.stateDigest,edited)
        try view.apply([second,first],forward: false)
        XCTAssertEqual(view.stateDigest,empty)
        XCTAssertNil(view.pages[address])
        XCTAssertNil(view.digests[address])
    }

    func testTypedForeignBlockDataAndPreviewMasksRemainPartOfFreshness() throws {
        var byte = DocumentView(),integer = DocumentView(),masked = DocumentView()
        let original = patch(0,metadata: .byte(7))
        try byte.apply([change(0,after: original)],forward: true)
        try integer.apply([change(0,after: patch(0,metadata: .int(7)))],forward: true)
        XCTAssertNotEqual(byte.stateDigest,integer.stateDigest)
        var preview = original
        preview.changedCells = Data(repeating: 1,count: 512)
        try masked.apply([change(0,after: preview)],forward: true)
        XCTAssertNotEqual(byte.stateDigest,masked.stateDigest)
        XCTAssertEqual(byte.pages[address]?[0]?.addedObjects?.first?.data["Custom"],.byte(7))
    }

    func testEntityRemovalAndTypedMetadataSurviveUndoAlongsideBlockPatches() throws {
        func command(_ field: NBT) throws -> DocumentCommand {
            let entities = try WorldEntity.read(.list(type: 10,[.compound(["id":.string("example:creature"),
                "UUID":.ints([1,2,3,4]),"Pos":.list(type: 6,[.double(-15),.double(1),.double(33)]),"Custom":field])]))
            return DocumentCommand(label: "Edit entity",selection: BlockSelection(.zero,.zero),changedBlocks: 0,pages: [],
                entities: [EntityChange(column: address,before: nil,after: entities)])
        }
        var view = DocumentView(),typed = DocumentView(),cleared = DocumentView()
        let blocks = change(0,after: patch(0))
        try view.apply([blocks],forward: true)
        typed = view; cleared = view
        let blockDigest = view.stateDigest,edit = try command(.byte(7))
        try view.apply(edit,forward: true)
        try typed.apply(command(.int(7)),forward: true)
        XCTAssertNotEqual(view.stateDigest,typed.stateDigest)
        let removal = DocumentCommand(label: "Remove entities",selection: BlockSelection(.zero,.zero),changedBlocks: 0,pages: [],
            entities: [EntityChange(column: address,before: nil,after: [])])
        try cleared.apply(removal,forward: true)
        XCTAssertNotEqual(cleared.stateDigest,blockDigest)
        let combined = view.stateDigest
        try view.apply([blocks],forward: false)
        XCTAssertNotNil(view.entityDigests[address])
        try view.apply([blocks],forward: true)
        XCTAssertEqual(view.stateDigest,combined)
        try view.apply(edit,forward: false)
        XCTAssertEqual(view.stateDigest,blockDigest)
        XCTAssertNil(view.entityDigests[address])
    }
}
