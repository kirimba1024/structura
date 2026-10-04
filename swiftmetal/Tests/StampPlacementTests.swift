import XCTest
@testable import Structura

final class StampPlacementTests: XCTestCase {
    @MainActor func testRayStampUsesTheHitFaceAndDragSpacingWithoutApply() async throws {
        let fixture = try StampInputFixture()
        defer { fixture.remove() }
        try await fixture.document.restore()
        fixture.prepare()
        fixture.editing.stamp(fixture.ray(2))
        await fixture.editing.waitForStamping()
        let first = await fixture.document.status()
        XCTAssertTrue(first.canUndo)
        XCTAssertNil(fixture.editing.preview)
        let initial = await fixture.state(2)
        XCTAssertEqual(initial,"minecraft:glass")
        fixture.editing.stamp(fixture.ray(2),spaced: true)
        await fixture.editing.waitForStamping()
        let repeated = await fixture.document.status()
        XCTAssertEqual(repeated.revision,first.revision,"The same drag sample must not stack copies on its own new blocks")
        fixture.editing.stamp(fixture.ray(3),spaced: true)
        await fixture.editing.waitForStamping()
        let skipped = await fixture.state(3)
        XCTAssertEqual(skipped,"minecraft:air")
        fixture.editing.stamp(fixture.ray(6),spaced: true)
        await fixture.editing.waitForStamping()
        let spaced = await fixture.state(6)
        XCTAssertEqual(spaced,"minecraft:glass")
        fixture.editing.freezeStamping()
        XCTAssertTrue(fixture.editing.isStamping)
        fixture.editing.stamp(fixture.ray(7),spaced: true)
        await fixture.editing.waitForStamping()
        let resumed = await fixture.state(7)
        XCTAssertEqual(resumed,"minecraft:glass")
        await fixture.editing.finish()
    }

    @MainActor func testPendingClicksArePreservedWhileDragSamplesAreCoalesced() async throws {
        let began = expectation(description: "First stamp target read began")
        let gate = StampReadGate(began: began)
        let fixture = try StampInputFixture(gate: gate)
        defer { fixture.remove() }
        try await fixture.document.restore()
        fixture.prepare()
        fixture.editing.stamp(fixture.ray(2))
        await fulfillment(of: [began],timeout: 2)
        fixture.editing.stamp(fixture.ray(6))
        fixture.editing.stamp(fixture.ray(10))
        fixture.editing.stamp(fixture.ray(11),spaced: true)
        fixture.editing.stamp(fixture.ray(14),spaced: true)
        await gate.release()
        await fixture.editing.waitForStamping()
        for x in [2,6,10,14] {
            let state = await fixture.state(x)
            XCTAssertEqual(state,"minecraft:glass")
        }
        let skipped = await fixture.state(11)
        XCTAssertEqual(skipped,"minecraft:air")
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count,4)
        await fixture.editing.finish()
    }

    @MainActor func testCancelledStampReadCannotApplyAfterStopping() async throws {
        let began = expectation(description: "Stamp target read began")
        let gate = StampReadGate(began: began)
        let fixture = try StampInputFixture(gate: gate)
        defer { fixture.remove() }
        try await fixture.document.restore()
        fixture.prepare()
        fixture.editing.stamp(fixture.ray(2))
        let pending = Task { await fixture.editing.waitForStamping() }
        await fulfillment(of: [began],timeout: 2)
        fixture.editing.stopStamping()
        await gate.release()
        await pending.value
        let status = await fixture.document.status()
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(fixture.editing.isStamping)
        XCTAssertNil(fixture.editing.preview)
        let original = await fixture.state(2)
        XCTAssertEqual(original,"minecraft:air")
        await fixture.editing.finish()
    }
}

@MainActor private final class StampInputFixture {
    let world: URL
    let document: WorldDocument
    let editing: EditingSession

    init(gate: StampReadGate? = nil) throws {
        world = try makeTestWorld()
        let store = WorldStore(world: world)
        document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { address in
            await gate?.wait()
            return try await store.documentSource(address)
        }
        editing = EditingSession(document: document) { _ in }
    }

    func prepare() {
        let glass = BlockState(name: "minecraft:glass",properties: [:])
        editing.showVirtual(BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [glass],indices: [0],objects: []),name: "Glass")
        editing.paste(stamping: true)
        editing.placement.spacing = 4
    }

    func ray(_ x: Int) -> BlockRay { BlockRay(origin: SIMD3(Double(x)+0.5,30,2.5),direction: SIMD3(0,-1,0)) }

    func state(_ x: Int) async -> String {
        let column = try? await document.column(ColumnAddress(x: 0,z: 0))
        return (column?.sections[1]?.state(x,0,2) ?? BlockFill.air).identifier
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}

private actor StampReadGate {
    let began: XCTestExpectation
    private var waiter: CheckedContinuation<Void,Never>?
    private var released = false

    init(began: XCTestExpectation) { self.began = began }

    func wait() async {
        guard !released else { return }
        began.fulfill()
        await withCheckedContinuation { waiter = $0 }
    }

    func release() { released = true; waiter?.resume(); waiter = nil }
}
