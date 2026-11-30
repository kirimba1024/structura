import Concurrency
import Formats
import Synchronization
import Voxel
import WorldModel
import XCTest

@testable import Document

final class PreparedEditTests: XCTestCase {
    func testClipboardCaptureKeepsOnlyTheDataAndMoveKeepsTheExactSource() async throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let lower = BlockPosition(x: -16, y: -16, z: -16)
        let upper = lower + SIMD3(2, 0, 0)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[(lower + SIMD3(1, 0, 0)).index] = 1
        let page = SectionPage(y: lower.section, palette: [stone, .omitted], indices: indices)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            DocumentSource(
                column: ChunkColumn(address: address, dataVersion: 3955, sections: [page.y: page], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let request = SelectionRequest(selection: BlockSelection(lower, upper), cells: [lower, lower + SIMD3(1, 0, 0)])
        let copy = try await document.copy(request, id: UUID(), retainingSource: false)
        let move = try await document.copy(request, id: UUID())
        let contents = try await document.readSelection(request, retainingSource: false)
        XCTAssertTrue(contents.value.hasSameBlocks(as: copy.value))
        XCTAssertEqual(contents.revision, copy.revision)
        XCTAssertNil(contents.request)
        XCTAssertNil(contents.sourceRequirement)
        XCTAssertEqual(copy.value.palette, move.value.palette)
        XCTAssertEqual(copy.value.indices, [0, BlockClipboard.omitted, BlockClipboard.omitted])
        XCTAssertEqual(copy.value.indices, move.value.indices)
        XCTAssertNil(copy.request)
        XCTAssertNil(copy.sourceRequirement)
        XCTAssertEqual(move.request?.cells, [lower])
        XCTAssertNotNil(move.sourceRequirement)
    }

    func testCopyCancellationInsideTheCellLoopReleasesTheSamePreparationWorker() async throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let sections = Dictionary(
            uniqueKeysWithValues: (0..<8).map { ($0, SectionPage(y: $0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))) })
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let selection = BlockSelection(.zero, .init(x: 127, y: 127, z: 127))
        let checkpoint = selection.columnCount + 3
        let entered = expectation(description: "Copy reached its cell loop")
        let gate = DispatchSemaphore(value: 0)
        let calls = Mutex(0)
        defer { gate.signal() }
        let copying = Task {
            try await document.copy(
                selection, id: UUID(),
                check: {
                    if calls.withLock({
                        $0 += 1
                        return $0 == checkpoint
                    }) {
                        entered.fulfill()
                        gate.wait()
                    }
                })
        }
        await fulfillment(of: [entered], timeout: 5)
        copying.cancel()
        gate.signal()
        do {
            _ = try await copying.value
            XCTFail("Cancelled Copy published its clipboard")
        } catch is CancellationError {}
        let next = try await document.compute.run { 42 }
        XCTAssertEqual(next, 42)
        XCTAssertEqual(calls.withLock { $0 }, checkpoint)
        let status = await document.status()
        let history = await document.history()
        XCTAssertFalse(status.busy)
        XCTAssertFalse(status.isDirty)
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testPreparedSparseMaskChangesOnlyItsCellsAcrossNegativeColumnsAndSections() async throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let points: Set<BlockPosition> = [.init(x: -17, y: -1, z: -1), .init(x: -16, y: 0, z: 0), .init(x: -1, y: 16, z: 15), .init(x: 0, y: 31, z: 16)]
        let selection = BlockSelection(.init(x: -17, y: -1, z: -1), .init(x: 0, y: 31, z: 16))
        let sections = Dictionary(
            uniqueKeysWithValues: (-1...1).map { ($0, SectionPage(y: $0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))) })
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let prepared = try await document.prepareEdit([RegionEdit(selection: selection, state: .air, cells: points)], label: "Sparse mask")
        XCTAssertEqual(prepared.edit.command.changedBlocks, points.count)
        let applied = try await document.apply(prepared.edit, id: UUID())
        XCTAssertEqual(applied?.changedBlocks, points.count)
        let value = try await document.readSelection(SelectionRequest(selection: selection))
        for y in selection.lower.y...selection.upper.y {
            for z in selection.lower.z...selection.upper.z {
                for x in selection.lower.x...selection.upper.x {
                    let point = BlockPosition(x: x, y: y, z: z)
                    XCTAssertEqual(value.value.state(point - selection.lower), points.contains(point) ? .air : stone)
                }
            }
        }
        _ = try await document.undo(id: UUID())
        let empty = try await document.prepareEdit([RegionEdit(selection: selection, state: .air, cells: [])], label: "Empty mask")
        XCTAssertEqual(empty.edit.command.changedBlocks, 0)
    }

    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let chest = BlockState(name: "minecraft:chest", properties: [:])
    private let address = ColumnAddress(x: 0, z: 0)
    private let point = BlockPosition(x: 1, y: 1, z: 1)

    private func source(_ address: ColumnAddress = ColumnAddress(x: 0, z: 0), objects: [BlockEntity] = []) -> DocumentSource {
        var indices = [UInt16](repeating: 0, count: 4096)
        for object in objects { indices[object.position.index] = 1 }
        return DocumentSource(
            column: ChunkColumn(
                address: address, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [stone, chest], indices: indices)], sourceBytes: 0, fingerprint: 0, blockEntities: objects),
            digest: Data([1]))
    }

    private func object(_ point: BlockPosition, value: Int64) -> BlockEntity {
        BlockEntity(
            position: point,
            data: .compound([
                "id": .string("minecraft:chest"), "x": .int(Int32(point.x)),
                "y": .int(Int32(point.y)), "z": .int(Int32(point.z)),
                "mod:data": .compound([
                    "value": .long(value),
                    "bytes": .bytes(Data([0, 255, 128])), "list": .list(type: 2, [.short(-3), .short(7)]),
                ]),
            ]))
    }

    func testPreparationUsesRealPatchesWithoutDuplicatingBlockNBTAndIsReadOnly() async throws {
        let original = source(objects: [object(point, value: 1)])
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { _ in original }
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [chest], indices: [0], objects: [object(.zero, value: 2)])
        let edits = [RegionEdit(selection: BlockSelection(point, point), pasting: clipboard)]
        let other = point + SIMD3(1, 0, 0)
        _ = try await document.fill(BlockSelection(other, other), with: .air, id: UUID())
        _ = try await document.edit(edits, label: "First NBT", id: UUID())
        let before = await document.snapshot()
        let history = await document.history()
        let next = BlockClipboard(dataVersion: 3955, size: clipboard.size, palette: [chest], indices: [0], objects: [object(.zero, value: 3)])
        let prepared = try await document.prepareEdit(
            [RegionEdit(selection: BlockSelection(point, point), pasting: next)],
            label: "Second NBT", context: [address])
        let still = await document.snapshot()
        let status = await document.status()
        XCTAssertEqual(still.stateDigest, before.stateDigest)
        XCTAssertEqual(still.revision, before.revision)
        XCTAssertFalse(status.busy)
        let unchangedHistory = await document.history()
        XCTAssertEqual(unchangedHistory.entries.count, history.entries.count)
        XCTAssertEqual(prepared.before[address]?.blockEntities, [object(point, value: 2)])
        XCTAssertEqual(prepared.after[address]?.blockEntities, [object(point, value: 3)])
        XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
        XCTAssertEqual(prepared.edit.summary, "Second NBT")
        let change = try await document.apply(prepared.edit, id: UUID())
        XCTAssertEqual(change?.changedBlocks, 1)
        XCTAssertEqual(change?.view.column(original.column).blockEntities, prepared.after[address]?.blockEntities)
        _ = try await document.undo(id: UUID())
        let undone = try await document.column(address)
        XCTAssertEqual(undone?.blockEntities, [object(point, value: 2)])
        _ = try await document.redo(id: UUID())
        let restored = try await document.column(address)
        XCTAssertEqual(restored?.blockEntities, [object(point, value: 3)])
    }

    func testCopiedRootsAndPassengersKeepPreparedUUIDsAcrossApplyUndoRedo() async throws {
        let original = source()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { _ in original }
        let root = try EntityCreation(identifier: "minecraft:cow", nbt: #"{Custom:7L,Passengers:[{id:"minecraft:pig",UUID:[I;5,6,7,8],Pos:[0.5d,0d,0.5d]}]}"#)
            .build(at: SIMD3(0.25, 0, 0.5), dataVersion: 3955)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: [root])
        let edit = RegionEdit(selection: BlockSelection(point, point), pasting: value, blocks: false)
        let prepared = try await document.prepareEdit([edit], label: "Paste", context: [address])
        let expected = try XCTUnwrap(prepared.after[address]?.entities)
        XCTAssertEqual(prepared.edit.summary, "Paste")
        XCTAssertEqual(expected.count, 2)
        XCTAssertNotEqual(EntityIdentity(expected[0].data), EntityIdentity(root))
        XCTAssertNotEqual(expected[0].data["Passengers"]?.items.first?["UUID"], root["Passengers"]?.items.first?["UUID"])
        let change = try await document.apply(prepared.edit, id: UUID())
        XCTAssertEqual(change?.placedEntityID, EntityIdentity(expected[0].data))
        XCTAssertEqual(change?.view.entities[address], expected)
        XCTAssertEqual(expected[0].data["Custom"], .long(7))
        _ = try await document.undo(id: UUID())
        let undone = try await document.column(address)
        XCTAssertEqual(undone?.entities, [])
        let redo = try await document.redo(id: UUID())
        XCTAssertEqual(redo.view.entities[address], expected)
    }

    func testPreparedLightPreservesOriginalValuesAcrossEarlierEditsOutsideTheCapturedContext() async throws {
        for offset in [0, -4] {
            let grass = BlockState(name: "minecraft:grass_block", properties: [:])
            let light = [0: SavedLightSection(sky: Data(repeating: 0, count: 2048), block: Data(repeating: 0, count: 2048))]
            let page = SectionPage(y: 0, palette: [grass], indices: [UInt16](repeating: 0, count: 4096))
            let sources = Dictionary(
                uniqueKeysWithValues: (offset...offset + 5).map { x in
                    let address = ColumnAddress(x: x, z: 0)
                    return (
                        address,
                        DocumentSource(
                            column: ChunkColumn(
                                address: address, dataVersion: 3955, sections: [0: page],
                                sourceBytes: 0, fingerprint: 0, light: light), digest: Data([1]))
                    )
                })
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { sources[$0] }
            let old = BlockPosition(x: offset * 16 + 1, y: 1, z: 1)
            let next = old + SIMD3(48, 0, 0)
            let neighbor = ColumnAddress(x: offset + 1, z: 0)
            let healthy = ColumnAddress(x: offset + 5, z: 0)
            _ = try await document.fill(BlockSelection(old, old), with: .air, id: UUID())
            let before = await document.snapshot()
            let history = await document.history()
            let prepared = try await document.prepareEdit(
                [RegionEdit(selection: BlockSelection(next, next), state: .air)],
                label: "Next edit", context: [neighbor, healthy])
            XCTAssertEqual(prepared.before[neighbor]?.light, light)
            XCTAssertEqual(prepared.after[neighbor]?.light, light)
            XCTAssertEqual(prepared.before[healthy]?.savedLight(x: 1, y: 1, z: 1), 0)
            XCTAssertEqual(prepared.after[healthy]?.light, light)
            let still = await document.snapshot()
            let unchanged = await document.history()
            XCTAssertEqual(still.stateDigest, before.stateDigest)
            XCTAssertEqual(unchanged.entries.count, history.entries.count)
            let accepted = try await document.apply(prepared.edit, id: UUID())
            let change = try XCTUnwrap(accepted)
            for address in prepared.after.keys {
                let actual = change.view.column(try XCTUnwrap(sources[address]).column)
                XCTAssertEqual(prepared.after[address], actual)
            }
            _ = try await document.undo(id: UUID())
            let prior = try await document.column(neighbor)
            XCTAssertEqual(prior?.light, light)
            _ = try await document.undo(id: UUID())
            let clean = try await document.column(neighbor)
            XCTAssertEqual(clean?.light, light)
            _ = try await document.redo(id: UUID())
            _ = try await document.redo(id: UUID())
            let redone = try await document.column(neighbor)
            let intact = try await document.column(healthy)
            XCTAssertEqual(redone?.light, light)
            XCTAssertEqual(intact?.savedLight(x: 1, y: 1, z: 1), 0)
        }
    }

    func testWrongDocumentHistoryTravelAndDiscardCannotAcceptAnOldPreparation() async throws {
        let original = source()
        let world = URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)
        let document = WorldDocument(world: world) { _ in original }
        let other = WorldDocument(world: world) { _ in original }
        let edits = [RegionEdit(selection: BlockSelection(point, point), state: .air)]
        let prepared = try await document.prepareEdit(edits, label: "Erase")
        let foreign = try await other.apply(prepared.edit, id: UUID())
        XCTAssertNil(foreign)
        _ = try await document.fill(BlockSelection(point, point), with: chest, id: UUID())
        let stale = try await document.apply(prepared.edit, id: UUID())
        XCTAssertNil(stale)
        _ = try await document.undo(id: UUID())
        let oldHistory = try await document.apply(prepared.edit, id: UUID())
        XCTAssertNil(oldHistory)
        _ = try await document.redo(id: UUID())
        let revision = await document.revision
        try await document.discardUnsavedChanges(expectedRevision: revision)
        let discardedRevision = await document.revision
        let discarded = try await document.apply(prepared.edit, id: UUID())
        XCTAssertGreaterThan(discardedRevision, revision)
        XCTAssertNil(discarded)
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(status.busy)
        let restored = try await document.column(address)
        XCTAssertEqual(restored?.sections[0]?.state(1, 1, 1), stone)
    }

    func testSourceChangeAfterPreviewRejectsAllPreparedPages() async throws {
        let sources = MutablePreparedSource(source: source())
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { _ in await sources.read() }
        let prepared = try await document.prepareEdit([RegionEdit(selection: BlockSelection(point, point), state: .air)], label: "Erase")
        await sources.changeDigest()
        do {
            _ = try await document.apply(prepared.edit, id: UUID())
            XCTFail("Changed source was accepted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("source world changed")) }
        let status = await document.status()
        XCTAssertFalse(status.busy)
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(status.isDirty)
    }

    func testPreparingDoesNotLockTheDocumentAndRejectsAConcurrentChange() async throws {
        let began = expectation(description: "Preparation reads its source")
        let sources = DelayedPreparedSource(source: source(), began: began)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { await sources.read($0) }
        let edits = [RegionEdit(selection: BlockSelection(point, point), state: .air)]
        let reading = Task { try await document.prepareEdit(edits, label: "Erase") }
        await fulfillment(of: [began], timeout: 3)
        let before = await document.status()
        XCTAssertFalse(before.busy)
        let other = BlockPosition(x: 17, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(other, other), with: .air, id: UUID())
        await sources.release()
        do {
            _ = try await reading.value
            XCTFail("Stale preparation was published")
        } catch is CancellationError {}
        let history = await document.history()
        let column = try await document.column(address)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), stone)
    }

    func testCancellationWhileCheckingPreparedSourcesDoesNotAppendHistory() async throws {
        let began = expectation(description: "Apply checks its source")
        let sources = DelayedPreparedSource(source: source(), began: began, delay: false)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { await sources.read($0) }
        let prepared = try await document.prepareEdit([RegionEdit(selection: BlockSelection(point, point), state: .air)], label: "Erase")
        await sources.delayNextRead()
        let applying = Task { try await document.apply(prepared.edit, id: UUID()) }
        await fulfillment(of: [began], timeout: 3)
        applying.cancel()
        await sources.release()
        do {
            _ = try await applying.value
            XCTFail("Cancelled edit was accepted")
        } catch is CancellationError {}
        let status = await document.status()
        XCTAssertFalse(status.busy)
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(status.isDirty)
    }

    func testUnknownRequiredSourceAndIncompleteChunkCannotBecomeAnEmptyPreview() async throws {
        let original = source()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in address.x == 0 ? original : nil }
        let selection = BlockSelection(point, BlockPosition(x: 17, y: 1, z: 1))
        do {
            _ = try await document.prepareEdit([RegionEdit(selection: selection, state: .air)], label: "Erase", context: [])
            XCTFail("Unknown source became air")
        } catch { XCTAssertTrue(error.localizedDescription.contains("unavailable")) }
        var incomplete = original.column
        incomplete.generationStatus = "noise"
        let pending = DocumentSource(column: incomplete, digest: original.digest)
        let generating = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { _ in pending }
        do {
            _ = try await generating.prepareEdit([RegionEdit(selection: BlockSelection(point, point), state: .air)], label: "Erase")
            XCTFail("Generating chunk was edited")
        } catch { XCTAssertTrue(error.localizedDescription.contains("still being generated")) }
        let status = await document.status()
        let pendingStatus = await generating.status()
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(pendingStatus.canUndo)
    }
}

private actor MutablePreparedSource {
    private var source: DocumentSource
    init(source: DocumentSource) { self.source = source }
    func read() -> DocumentSource { source }
    func changeDigest() { source = DocumentSource(column: source.column, digest: Data([2])) }
}

private actor DelayedPreparedSource {
    private let source: DocumentSource
    private let began: XCTestExpectation
    private var delaying: Bool
    private var waiter: CheckedContinuation<Void, Never>?
    init(source: DocumentSource, began: XCTestExpectation, delay: Bool = true) {
        self.source = source
        self.began = began
        delaying = delay
    }
    func delayNextRead() { delaying = true }
    func read(_ address: ColumnAddress) async -> DocumentSource {
        if address.x == 0, delaying {
            delaying = false
            began.fulfill()
            await withCheckedContinuation { waiter = $0 }
        }
        let column = ChunkColumn(address: address, dataVersion: source.column.dataVersion, sections: source.column.sections, sourceBytes: 0, fingerprint: 0)
        return DocumentSource(column: column, digest: source.digest)
    }
    func release() {
        waiter?.resume()
        waiter = nil
    }
}
