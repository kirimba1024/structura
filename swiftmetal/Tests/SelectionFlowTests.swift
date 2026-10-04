import XCTest
@testable import Structura

final class SelectionFlowTests: XCTestCase {
    func testSurfaceSkipsAirAndOmittedCells() {
        let air = BlockState(name: "minecraft:air",properties: [:]),stone = BlockState(name: "minecraft:stone",properties: [:])
        var lower = [UInt16](repeating: 0,count: 4096),upper = [UInt16](repeating: 0,count: 4096)
        for y in 0..<8 { for i in 0..<256 { lower[y*256+i] = 1 } }
        upper[3+3*16+4*256] = 1; upper[5+5*16+9*256] = 2
        let column = ChunkColumn(address: ColumnAddress(x: 0,z: 0),dataVersion: 3955,sections: [
            0: SectionPage(y: 0,palette: [air,stone],indices: lower),1: SectionPage(y: 1,palette: [air,stone,.omitted],indices: upper)],sourceBytes: 0,fingerprint: 0)
        XCTAssertEqual(column.surface(x: 3,z: 3),20); XCTAssertEqual(column.surface(x: 0,z: 0),7)
        XCTAssertEqual(column.surface(x: 5,z: 5),7); XCTAssertEqual(column.surface(x: -13,z: 19),20)
        XCTAssertNil(ChunkColumn(address: ColumnAddress(x: 0,z: 0),dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0).surface(x: 0,z: 0))
    }

    @MainActor func testClickSelectsOneBlockAndShiftExtendsFromAnchor() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let editing = EditingSession(document: document) { _ in }
        func p(_ x: Int) -> BlockPosition { BlockPosition(x: x,y: 1,z: 1) }
        editing.choose(p(1),extending: false)
        XCTAssertEqual(editing.selection,BlockSelection(p(1),p(1)))
        editing.choose(p(4),extending: true)
        XCTAssertEqual(editing.selection,BlockSelection(p(1),p(4)))
        editing.choose(p(6),extending: true)
        XCTAssertEqual(editing.selection,BlockSelection(p(1),p(6)))
        editing.choose(p(9),extending: false)
        XCTAssertEqual(editing.selection,BlockSelection(p(9),p(9)))
        editing.choose(p(7),extending: true)
        XCTAssertEqual(editing.selection,BlockSelection(p(7),p(9)))
        editing.pickingCorner = false
        editing.choose(p(2),extending: false)
        XCTAssertEqual(editing.cornerA,p(2)); XCTAssertEqual(editing.cornerB,p(7))
        XCTAssertNil(editing.pickingCorner)
        editing.choose(p(5),extending: false)
        XCTAssertEqual(editing.selection,BlockSelection(p(5),p(5)))
    }
}
