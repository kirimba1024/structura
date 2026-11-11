import CryptoKit
import Document
import WorldModel
import XCTest

final class DocumentBaselineTests: XCTestCase {
    private func column(_ x: Int, metadata: NBT = .long(91)) -> ChunkColumn {
        let address = ColumnAddress(x: x, z: 0)
        let position = BlockPosition(x: x * 16, y: 0, z: 0)
        return ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air], indices: Array(repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 1,
            blockEntities: [BlockEntity(position: position, data: .compound(["id": .string("example:container"), "foreign": metadata]))])
    }

    func testRetainedBaselinesKeepTheExistingCanonicalJSONDigestAndTerrainKeys() throws {
        let first = column(0)
        let second = column(1)
        let columns = [first.address: first, second.address: second]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var view = DocumentView()
        try view.setBaselines(columns)
        let digests = view.baselineDigests
        let key = view.key(Data([7]), at: first.address)
        for (address, column) in columns { XCTAssertEqual(digests[address], Data(SHA256.hash(data: try encoder.encode(column)))) }
        try view.setBaselines(columns)
        XCTAssertEqual(view.baselineDigests, digests)
        XCTAssertEqual(view.key(Data([7]), at: first.address), key)
    }

    func testReplacingAddingAndRemovingBaselinesMatchesFreshPreparation() throws {
        let first = column(0)
        let second = column(1)
        let replacement = column(0, metadata: .int(91))
        let third = column(2)
        var retained = DocumentView()
        var fresh = DocumentView()
        try retained.setBaselines([first.address: first, second.address: second])
        let original = retained.baselineDigests[first.address]
        let columns = [replacement.address: replacement, third.address: third]
        try retained.setBaselines(columns)
        try fresh.setBaselines(columns)
        XCTAssertEqual(retained.baselines, columns)
        XCTAssertEqual(retained.baselineDigests, fresh.baselineDigests)
        XCTAssertNotEqual(retained.baselineDigests[first.address], original)
        XCTAssertNil(retained.baselineDigests[second.address])
        for address in [first.address, second.address, third.address] {
            XCTAssertEqual(retained.key(Data([7]), at: address), fresh.key(Data([7]), at: address))
        }
        try retained.setBaselines([:])
        XCTAssertTrue(retained.baselines.isEmpty)
        XCTAssertTrue(retained.baselineDigests.isEmpty)
    }

    func testFailedEncodingDoesNotPublishHalfPreparedBaselines() throws {
        let first = column(0)
        var invalid = column(1)
        invalid.entities = [WorldEntity(id: "example:entity", position: SIMD3(.nan, 0, 0), yaw: 0, data: .compound([:]))]
        var view = DocumentView()
        try view.setBaselines([first.address: first])
        let digests = view.baselineDigests
        XCTAssertThrowsError(try view.setBaselines([invalid.address: invalid]))
        XCTAssertEqual(view.baselines, [first.address: first])
        XCTAssertEqual(view.baselineDigests, digests)
    }
}
