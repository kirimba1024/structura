import XCTest
@testable import Structura

final class DocumentReadTests: XCTestCase {
    func testSharedSelectionRequestCapturesItsShapeAndRevision() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let box = BlockSelection(BlockPosition(x: 1,y: 1,z: 1),BlockPosition(x: 3,y: 3,z: 3))
        let request = SelectionRequest(selection: box,shape: .shell)
        let captured = try await document.readSelection(request)
        XCTAssertEqual(captured.revision,0)
        XCTAssertEqual(captured.value.indices.filter { $0 != BlockClipboard.omitted }.count,26)
        let status = await document.status()
        XCTAssertFalse(status.busy)
        _ = try await document.fill(box,with: BlockFill.air,id: UUID())
        let next = try await document.readSelection(request)
        XCTAssertEqual(next.revision,1)
        XCTAssertNotEqual(next.value.palette,captured.value.palette)
        XCTAssertEqual(next.value.indices.filter { $0 != BlockClipboard.omitted }.count,26)
    }

    func testBackgroundReadDoesNotLockEditsAndKeepsUnrelatedChanges() async throws {
        try await readingWithConcurrentEdit(inSelection: false)
    }

    func testBackgroundReadRejectsAChangeToItsSelection() async throws {
        try await readingWithConcurrentEdit(inSelection: true)
    }

    private func readingWithConcurrentEdit(inSelection: Bool) async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let began = expectation(description: "Background read")
        let source = DelayedSelectionSource(began: began)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) {
            await source.read($0)
        }
        try await document.restore()
        let point = BlockPosition(x: 1,y: 1,z: 1)
        let reading = Task { try await document.readSelection(SelectionRequest(selection: BlockSelection(point,point))) }
        await fulfillment(of: [began],timeout: 3)
        let before = await document.status()
        XCTAssertFalse(before.busy)
        let target = inSelection ? point : BlockPosition(x: 17,y: 1,z: 1)
        let change = try await document.fill(BlockSelection(target,target),with: BlockFill.air,id: UUID())
        XCTAssertEqual(change.changedBlocks,1)
        await source.release()
        if inSelection {
            do { _ = try await reading.value; XCTFail("A stale selection was published") }
            catch is CancellationError {}
        } else {
            let captured = try await reading.value
            XCTAssertEqual(captured.value.state(BlockPosition(x: 0,y: 0,z: 0)),BlockState(name: "minecraft:stone",properties: [:]))
        }
        let state = await document.status()
        XCTAssertEqual(state.revision,1)
        XCTAssertTrue(state.canUndo)
    }

    @MainActor func testLateSurfaceReadCannotUndoANewerMapSelection() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let began = expectation(description: "Surface read")
        let source = DelayedSelectionSource(began: began)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) {
            await source.read($0)
        }
        try await document.restore()
        let editing = EditingSession(document: document) { _ in }
        editing.selectMapPoint(BlockPosition(x: 1,y: 0,z: 1),exact: false,extending: false)
        await fulfillment(of: [began],timeout: 3)
        let latest = BlockPosition(x: 17,y: 7,z: 1)
        editing.selectMapPoint(latest,exact: true,extending: false)
        await source.release()
        await editing.waitForSelection()
        XCTAssertEqual(editing.selection,BlockSelection(latest,latest))
        await editing.finish()
    }
}

private actor DelayedSelectionSource {
    let began: XCTestExpectation
    private var waiter: CheckedContinuation<Void,Never>?
    private var released = false
    private var delaying = false

    init(began: XCTestExpectation) { self.began = began }

    func read(_ address: ColumnAddress) async -> DocumentSource {
        if address.x == 0,!released,!delaying {
            delaying = true
            began.fulfill()
            await withCheckedContinuation { waiter = $0 }
        }
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        let page = SectionPage(y: 0,palette: [stone],indices: Array(repeating: 0,count: 4096))
        return DocumentSource(column: ChunkColumn(address: address,dataVersion: 3955,sections: [0:page],sourceBytes: 0,fingerprint: 0),digest: Data([1]))
    }

    func release() { released = true; waiter?.resume(); waiter = nil }
}
