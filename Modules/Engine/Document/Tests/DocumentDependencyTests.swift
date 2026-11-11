import WorldModel
import XCTest

@testable import Document

final class DocumentDependencyTests: XCTestCase {
    func testLocalSignatureIncludesAllOwnersAndClipsNegativeSectionsAndExtent() throws {
        let address = ColumnAddress(x: -1, z: -1)
        let outside = ColumnAddress(x: 100, z: 100)
        var view = DocumentView()
        view.pageDigests[address] = [-1: Data([1]), 0: Data([2])]
        view.entityDigests[address] = Data([3])
        try view.setBaselines([address: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)])
        let baseline = try XCTUnwrap(view.baselineDigests[address])
        view.created[address] = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        view.pageDigests[outside] = [0: Data([8])]
        view.extent = BlockSelection(BlockPosition(x: -4, y: -4, z: -4), BlockPosition(x: 31, y: 31, z: 31))
        let selection = BlockSelection(BlockPosition(x: -6, y: -6, z: -6), BlockPosition(x: -1, y: -1, z: -1))
        let clipped = BlockSelection(BlockPosition(x: -4, y: -4, z: -4), BlockPosition(x: -1, y: -1, z: -1))
        let version = DocumentColumnVersion(pages: [-1: Data([1])], entities: Data([3]), baseline: baseline, created: 3955)
        XCTAssertEqual(view.dependencies(in: selection), DocumentDependencies(columns: [address: version], extent: clipped))
        var blocks = version
        blocks.entities = nil
        XCTAssertEqual(view.dependencies(in: selection, entities: false), DocumentDependencies(columns: [address: blocks], extent: clipped))
    }

    func testWideSparseSignatureDoesNotTurnUnknownColumnsIntoVersions() throws {
        let address = ColumnAddress(x: 0, z: 0)
        let entityOnly = address.offset(1, 0)
        let outside = address.offset(-1, 0)
        var view = DocumentView()
        view.pageDigests[address] = [0: Data([1]), 2: Data([2])]
        view.entityDigests[entityOnly] = Data([3])
        try view.setBaselines([outside: ChunkColumn(address: outside, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)])
        let bounds = BlockSelection(.zero, BlockPosition(x: 1023, y: 15, z: 1023))
        XCTAssertEqual(
            view.dependencies(in: bounds),
            DocumentDependencies(
                columns: [
                    address: DocumentColumnVersion(pages: [0: Data([1])]), entityOnly: DocumentColumnVersion(entities: Data([3])),
                ], extent: nil))
        XCTAssertEqual(
            view.dependencies(in: bounds, entities: false),
            DocumentDependencies(
                columns: [
                    address: DocumentColumnVersion(pages: [0: Data([1])])
                ], extent: nil))
    }

    func testDenseLocalAndSparseWidePathsProduceTheSameRegionalVersions() throws {
        let address = ColumnAddress(x: 0, z: 0)
        let neighbor = address.offset(1, 0)
        var local = DocumentView()
        local.pageDigests[address] = [0: Data([1])]
        try local.setBaselines([neighbor: ChunkColumn(address: neighbor, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)])
        let baseline = try XCTUnwrap(local.baselineDigests[neighbor])
        let bounds = BlockSelection(.zero, BlockPosition(x: 31, y: 15, z: 15))
        let expected = DocumentDependencies(
            columns: [
                address: DocumentColumnVersion(pages: [0: Data([1])]),
                neighbor: DocumentColumnVersion(baseline: baseline),
            ], extent: nil)
        XCTAssertEqual(local.dependencies(in: bounds), expected)
        var retained = local
        for index in 2..<256 { retained.pageDigests[ColumnAddress(x: index, z: 0)] = [0: Data([7])] }
        XCTAssertEqual(retained.dependencies(in: bounds), expected)
        retained.pageDigests[address]?[0] = Data([9])
        XCTAssertNotEqual(retained.dependencies(in: bounds), expected)
    }

    func testEmptyDocumentDoesNotEnumerateAnUnboundedSelection() {
        let selection = BlockSelection(BlockPosition(x: Int.min, y: 0, z: Int.min), BlockPosition(x: Int.max, y: 0, z: Int.max))
        XCTAssertEqual(selection.columnCount, Int.max)
        XCTAssertEqual(DocumentView().dependencies(in: selection), DocumentDependencies(columns: [:], extent: nil))
    }
}
