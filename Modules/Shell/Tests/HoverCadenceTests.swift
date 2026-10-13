import Inspection
import Editing
import Document
import Meshing
import Voxel
import WorldModel
import XCTest

@MainActor final class HoverCadenceTests: XCTestCase {
    private func document() -> WorldDocument {
        let address = ColumnAddress(x: 0,z: 0),stone = BlockState(name: "minecraft:stone",properties: [:])
        let source = DocumentSource(column: ChunkColumn(address: address,dataVersion: 3955,
            sections: [0:SectionPage(y: 0,palette: [stone],indices: [UInt16](repeating: 0,count: 4096))],sourceBytes: 0,fingerprint: 0),digest: Data([1]))
        return WorldDocument(world: URL(fileURLWithPath: "/in-memory/hover-cadence")) { $0 == address ? source : nil }
    }
    private func ray(_ x: Double) -> BlockRay { BlockRay(origin: SIMD3(x,20,1.5),direction: SIMD3(0,-1,0)) }

    func testFirstResultAndExplicitClickDoNotWaitForTheNextHoverUpdate() async throws {
        let began = expectation(description: "Hover result installed before cooldown")
        let gate = HoverUpdateGate(began: began),document = document()
        let inspection = SceneInspection(waitForUpdate: { await gate.wait() })
        inspection.connect(document); inspection.update(ray(1.5),entities: false)
        await fulfillment(of: [began],timeout: 3)
        XCTAssertEqual(inspection.block,BlockPosition(x: 1,y: 15,z: 1))
        XCTAssertTrue(inspection.label.contains("Stone"))
        inspection.update(ray(2.5),entities: false); inspection.update(ray(3.5),entities: false)
        let editing = EditingSession(document: document) { _ in }
        editing.pick(ray(3.5),extending: false); await editing.waitForSelection()
        XCTAssertEqual(editing.selection?.lower,BlockPosition(x: 3,y: 15,z: 1))
        XCTAssertEqual(inspection.block,BlockPosition(x: 1,y: 15,z: 1))
        await gate.release(); await inspection.waitUntilIdle()
        XCTAssertEqual(inspection.block,BlockPosition(x: 3,y: 15,z: 1))
        let calls = await gate.calls
        XCTAssertEqual(calls,2)
        inspection.clear(); await editing.finish()
    }

    func testClearDuringTheHoverCooldownRejectsThePendingTarget() async throws {
        let began = expectation(description: "Hover waiting after first result"),gate = HoverUpdateGate(began: began)
        let inspection = SceneInspection(waitForUpdate: { await gate.wait() })
        inspection.connect(document()); inspection.update(ray(1.5),entities: false)
        await fulfillment(of: [began],timeout: 3)
        inspection.update(ray(2.5),entities: false); inspection.clear()
        await gate.release(); await inspection.waitUntilIdle()
        XCTAssertNil(inspection.block); XCTAssertNil(inspection.outline); XCTAssertTrue(inspection.label.isEmpty)
        let calls = await gate.calls
        XCTAssertEqual(calls,1)
    }
}

private actor HoverUpdateGate {
    let began: XCTestExpectation
    private var released = false
    private var waiter: CheckedContinuation<Void,Never>?
    private(set) var calls = 0
    init(began: XCTestExpectation) { self.began = began }
    func wait() async {
        calls += 1
        if calls == 1 { began.fulfill() }
        if !released { await withCheckedContinuation { waiter = $0 } }
    }
    func release() { released = true; waiter?.resume(); waiter = nil }
}
