import WorldModel
import XCTest
@testable import Document

final class DocumentDependencyTests: XCTestCase {
    func testLocalSignatureIncludesAllOwnersAndClipsNegativeSectionsAndExtent() {
        let address = ColumnAddress(x: -1,z: -1),outside = ColumnAddress(x: 100,z: 100)
        var view = DocumentView()
        view.pageDigests[address] = [-1:Data([1]),0:Data([2])]
        view.entityDigests[address] = Data([3]); view.baselineDigests[address] = Data([4])
        view.created[address] = ChunkColumn(address: address,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0)
        view.pageDigests[outside] = [0:Data([8])]
        view.extent = BlockSelection(BlockPosition(x: -4,y: -4,z: -4),BlockPosition(x: 31,y: 31,z: 31))
        let selection = BlockSelection(BlockPosition(x: -6,y: -6,z: -6),BlockPosition(x: -1,y: -1,z: -1))
        let clipped = BlockSelection(BlockPosition(x: -4,y: -4,z: -4),BlockPosition(x: -1,y: -1,z: -1))
        let version = DocumentColumnVersion(pages: [-1:Data([1])],entities: Data([3]),baseline: Data([4]),created: 3955)
        XCTAssertEqual(view.dependencies(in: selection),DocumentDependencies(columns: [address:version],extent: clipped))
        var blocks = version; blocks.entities = nil
        XCTAssertEqual(view.dependencies(in: selection,entities: false),DocumentDependencies(columns: [address:blocks],extent: clipped))
    }

    func testWideSparseSignatureDoesNotTurnUnknownColumnsIntoVersions() {
        let address = ColumnAddress(x: 0,z: 0),entityOnly = address.offset(1,0),outside = address.offset(-1,0)
        var view = DocumentView()
        view.pageDigests[address] = [0:Data([1]),2:Data([2])]
        view.entityDigests[entityOnly] = Data([3])
        view.baselineDigests[outside] = Data([4])
        let bounds = BlockSelection(.zero,BlockPosition(x: 1023,y: 15,z: 1023))
        XCTAssertEqual(view.dependencies(in: bounds),DocumentDependencies(columns: [
            address:DocumentColumnVersion(pages: [0:Data([1])]),entityOnly:DocumentColumnVersion(entities: Data([3]))],extent: nil))
        XCTAssertEqual(view.dependencies(in: bounds,entities: false),DocumentDependencies(columns: [
            address:DocumentColumnVersion(pages: [0:Data([1])])],extent: nil))
    }

    func testDenseLocalAndSparseWidePathsProduceTheSameRegionalVersions() {
        let address = ColumnAddress(x: 0,z: 0),neighbor = address.offset(1,0)
        var local = DocumentView()
        local.pageDigests[address] = [0:Data([1])]
        local.baselineDigests[neighbor] = Data([2])
        let bounds = BlockSelection(.zero,BlockPosition(x: 31,y: 15,z: 15))
        let expected = DocumentDependencies(columns: [address:DocumentColumnVersion(pages: [0:Data([1])]),
            neighbor:DocumentColumnVersion(baseline: Data([2]))],extent: nil)
        XCTAssertEqual(local.dependencies(in: bounds),expected)
        var retained = local
        for index in 2..<256 { retained.pageDigests[ColumnAddress(x: index,z: 0)] = [0:Data([7])] }
        XCTAssertEqual(retained.dependencies(in: bounds),expected)
        retained.pageDigests[address]?[0] = Data([9])
        XCTAssertNotEqual(retained.dependencies(in: bounds),expected)
    }

    func testEmptyDocumentDoesNotEnumerateAnUnboundedSelection() {
        let selection = BlockSelection(BlockPosition(x: Int.min,y: 0,z: Int.min),BlockPosition(x: Int.max,y: 0,z: Int.max))
        XCTAssertEqual(selection.columnCount,Int.max)
        XCTAssertEqual(DocumentView().dependencies(in: selection),DocumentDependencies(columns: [:],extent: nil))
    }
}
