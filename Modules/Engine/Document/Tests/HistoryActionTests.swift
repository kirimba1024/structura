import Document
import Formats
import Foundation
import Synchronization
import Voxel
import WorldModel
import XCTest

final class HistoryActionTests: XCTestCase {
    func testLargeHistoryPreviewAndUndoOnlyKeepTheExistingResourceBound() async throws {
        let reads = Mutex(0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            reads.withLock { $0 += 1 }
            return DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let bounds = BlockSelection(.zero, .init(x: 511, y: 31, z: 15))
        _ = try await document.fill(bounds, with: glass, id: UUID())
        let history = await document.history()
        XCTAssertEqual(history.entries.last?.selectiveRestriction, .changeLimit)
        let identifier = try await command(document)
        try await fill(document, x: 1, state: dirt, label: "Later fill")
        let before = reads.withLock { $0 }

        let occupied = expectation(description: "Document computation is occupied")
        let finished = expectation(description: "Bounds inspection returns while computation is occupied")
        let release = DispatchSemaphore(value: 0)
        let worker = Task {
            try await document.compute.run {
                occupied.fulfill()
                _ = release.wait(timeout: .now() + 10)
            }
        }
        await fulfillment(of: [occupied], timeout: 5)
        let preview = Task {
            defer { finished.fulfill() }
            return try await document.inspectHistory(identifier)
        }
        await fulfillment(of: [finished], timeout: 5)
        release.signal()
        try await worker.value
        let inspection = try await preview.value
        XCTAssertEqual(inspection.bounds, bounds)
        XCTAssertNil(inspection.before)
        XCTAssertNil(inspection.after)
        XCTAssertTrue(inspection.detail.contains("Bounds only"))
        do {
            try await undoOnly(document, identifier)
            XCTFail("An unbounded inverse was prepared")
        } catch { XCTAssertTrue(error.localizedDescription.contains("131,072")) }
        XCTAssertEqual(reads.withLock { $0 }, before)
    }

    func testChangedSourceRefusesInspectionAndSelectiveUndoWithoutChangingTheView() async throws {
        let original = DocumentSource(
            column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        let source = Mutex(original)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { _ in source.withLock { $0 } }
        try await fill(document, x: 1, state: glass, label: "First")
        let identifier = try await command(document)
        let before = await document.snapshot()
        let history = await document.history()
        source.withLock { $0 = DocumentSource(column: original.column, digest: Data([2])) }
        do {
            _ = try await document.inspectHistory(identifier)
            XCTFail("Changed source was inspected")
        } catch { XCTAssertTrue(error.localizedDescription.contains("source world changed")) }
        do {
            try await undoOnly(document, identifier)
            XCTFail("Changed source was reverted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("source world changed")) }
        let after = await document.snapshot()
        let unchanged = await document.history()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(unchanged, history)
    }
    private let address = ColumnAddress(x: 0, z: 0)
    private let stone = BlockState(name: "minecraft:stone", properties: [:])
    private let glass = BlockState(name: "minecraft:glass", properties: [:])
    private let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    private let chest = BlockState(name: "minecraft:chest", properties: ["facing": "north", "type": "single", "waterlogged": "false"])
    private func document(objects: [BlockEntity] = [], entities: [NBT] = []) throws -> WorldDocument {
        var indices = [UInt16](repeating: 0, count: 4096)
        for object in objects { indices[object.position.index] = 1 }
        let source = DocumentSource(
            column: ChunkColumn(
                address: address, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [stone, chest], indices: indices)], sourceBytes: 0, fingerprint: 0,
                entities: try WorldEntity.read(.list(type: 10, entities)), blockEntities: objects), digest: Data([1]))
        return WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { column in column == source.column.address ? source : nil }
    }
    private func fill(_ document: WorldDocument, x: Int, state: BlockState, label: String) async throws {
        let point = BlockPosition(x: x, y: 1, z: 1)
        _ = try await document.edit([RegionEdit(selection: BlockSelection(point, point), state: state)], label: label, id: UUID())
    }
    private func undoOnly(_ document: WorldDocument, _ id: UUID) async throws {
        let revision = await document.revision
        _ = try await document.undoOnly(id, revision: revision, id: UUID())
    }
    private func command(_ document: WorldDocument, first: Bool = true) async throws -> UUID {
        let entries = await document.history().entries
        return try XCTUnwrap((first ? entries.first : entries.last)?.commandID)
    }
    private func column(_ document: WorldDocument) async throws -> ChunkColumn {
        let value = try await document.column(address)
        return try XCTUnwrap(value)
    }

    func testUndoOnlyRetainsAdjacentIndependentCellsAndItsCompensationHasNormalUndoRedo() async throws {
        let document = try document()
        try await fill(document, x: 1, state: glass, label: "First")
        let first = try await command(document)
        try await fill(document, x: 2, state: dirt, label: "Later")
        let accepted = await document.snapshot()
        try await undoOnly(document, first)
        var column = try await column(document)
        XCTAssertEqual(column.sections[0]?.state(1, 1, 1), stone)
        XCTAssertEqual(column.sections[0]?.state(2, 1, 1), dirt)
        let history = await document.history()
        XCTAssertEqual(history.entries.map(\.label), ["First", "Later", "Undo First only"])
        XCTAssertEqual(history.cursor, 3)
        XCTAssertEqual(history.selectivelyUndoneActionIDs, [first])
        do {
            try await undoOnly(document, first)
            XCTFail("Stale selective Undo was accepted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("selective state changed")) }
        let unchanged = await document.history()
        XCTAssertEqual(unchanged, history)

        _ = try await document.undo(id: UUID())
        let restored = await document.snapshot()
        let restoredHistory = await document.history()
        XCTAssertEqual(restored.stateDigest, accepted.stateDigest)
        XCTAssertTrue(restoredHistory.selectivelyUndoneActionIDs.isEmpty)
        _ = try await document.redo(id: UUID())
        let repeatedUndo = await document.history()
        XCTAssertEqual(repeatedUndo.selectivelyUndoneActionIDs, [first])

        try await fill(document, x: 3, state: glass, label: "Another edit")
        let revision = await document.revision
        _ = try await document.changeOnly(first, direction: .redo, revision: revision, id: UUID())
        column = try await self.column(document)
        let reapplied = await document.history()
        XCTAssertEqual(reapplied.entries.map(\.label), ["First", "Later", "Undo First only", "Another edit", "Redo First only"])
        XCTAssertTrue(reapplied.selectivelyUndoneActionIDs.isEmpty)
        XCTAssertEqual(column.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(column.sections[0]?.state(2, 1, 1), dirt)
        XCTAssertEqual(column.sections[0]?.state(3, 1, 1), glass)

        _ = try await document.undo(id: UUID())
        let undoneRedo = await document.history()
        XCTAssertEqual(undoneRedo.selectivelyUndoneActionIDs, [first])
        _ = try await document.redo(id: UUID())
        let redone = await document.history()
        XCTAssertEqual(redone, reapplied)
        try await undoOnly(document, first)
        let repeated = await document.history()
        XCTAssertEqual(repeated.selectivelyUndoneActionIDs, [first])
    }

    func testSelectiveRedoRefusesOverlapAndCutsOnlyTheInactiveBranchAfterThatEditIsUndone() async throws {
        let document = try document()
        try await fill(document, x: 1, state: glass, label: "Fill")
        let first = try await command(document)
        try await fill(document, x: 2, state: dirt, label: "Fill")
        let second = try await command(document, first: false)
        try await undoOnly(document, first)
        try await fill(document, x: 1, state: dirt, label: "Overwrite")
        let overlapping = try await command(document, first: false)
        let before = await document.snapshot()
        let history = await document.history()
        do {
            _ = try await document.changeOnly(first, direction: .redo, revision: before.revision, id: UUID())
            XCTFail("Selective Redo overwrote a later action")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Overwrite"))
            XCTAssertTrue(error.localizedDescription.contains("Nothing was changed"))
        }
        let after = await document.snapshot()
        let unchanged = await document.history()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(unchanged, history)

        _ = try await document.undo(id: UUID())
        let revision = await document.revision
        _ = try await document.changeOnly(first, direction: .redo, revision: revision, id: UUID())
        let branch = await document.history()
        XCTAssertFalse(branch.entries.contains { $0.commandID == overlapping })
        XCTAssertEqual(branch.entries.prefix(2).compactMap(\.commandID), [first, second])
        XCTAssertTrue(branch.selectivelyUndoneActionIDs.isEmpty)
        XCTAssertEqual(branch.cursor, branch.entries.count)
        let result = try await column(document)
        XCTAssertEqual(result.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(result.sections[0]?.state(2, 1, 1), dirt)
    }

    func testOverlappingLaterWritesRefuseAtomicallyEvenWhenTheyReturnToTheSameValue() async throws {
        let document = try document()
        try await fill(document, x: 1, state: glass, label: "First")
        let first = try await command(document)
        try await fill(document, x: 1, state: dirt, label: "Overwrite")
        try await fill(document, x: 1, state: glass, label: "Return")
        let before = await document.snapshot()
        let history = await document.history()
        do {
            try await undoOnly(document, first)
            XCTFail("Overlapping history was accepted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Nothing was changed")) }
        let after = await document.snapshot()
        let unchanged = await document.history()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(unchanged, history)
    }

    func testTypedBlockDataInverseKeepsAnotherContainersLaterChanges() async throws {
        func object(_ x: Int, _ number: Int64) -> BlockEntity {
            let point = BlockPosition(x: x, y: 1, z: 1)
            return BlockEntity(
                position: point,
                data: .compound([
                    "id": .string("minecraft:chest"), "x": .int(Int32(x)), "y": .int(1), "z": .int(1),
                    "Items": .list(type: 10, []),
                    "foreign": .compound(["long": .long(number), "shorts": .list(type: 2, [.short(-7)]), "bytes": .bytes(Data([128, 255]))]),
                ]))
        }
        let document = try document(objects: [object(1, 1), object(2, 2)])
        func update(_ x: Int, _ value: Int64) async throws {
            let original = object(x, value)
            let point = original.position
            let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [chest], indices: [0], objects: [original.moved(to: .zero)])
            _ = try await document.edit([RegionEdit(selection: BlockSelection(point, point), pasting: clipboard)], label: "NBT \(x)", id: UUID())
        }
        try await update(1, 11)
        let first = try await command(document)
        try await update(2, 22)
        try await undoOnly(document, first)
        let column = try await column(document)
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: column.blockEntities.map { ($0.position, $0) }),
            Dictionary(uniqueKeysWithValues: [object(1, 1), object(2, 22)].map { ($0.position, $0) }))
        _ = try await document.undo(id: UUID())
        _ = try await document.redo(id: UUID())
        let repeated = try await self.column(document)
        XCTAssertEqual(repeated.blockEntities, column.blockEntities)
    }

    func testEntityInversePreservesPassengersAndLaterIndependentRootsInTheSameChunk() async throws {
        func root(_ id: Int32, _ age: Int32, passenger: Bool = false) -> NBT {
            var fields: [String: NBT] = [
                "id": .string("minecraft:cow"), "UUID": .ints([0, 0, 0, id]), "Age": .int(age),
                "Pos": .list(type: 6, [.double(1.5), .double(1), .double(1.5)]), "foreign": .long(91),
            ]
            if passenger { fields["Passengers"] = .list(type: 10, [root(3, -7)]) }
            return .compound(fields)
        }
        let a = root(1, 0, passenger: true)
        let b = root(2, 0)
        let changedA = root(1, 10, passenger: true)
        let changedB = root(2, 20)
        let document = try document(entities: [a, b])
        let point = BlockPosition(x: 1, y: 1, z: 1)
        func update(_ old: NBT, _ new: NBT) async throws {
            _ = try await document.edit(
                [
                    RegionEdit(selection: BlockSelection(point, point), patchingEntities: EntityPatch(before: [old], after: [new], scoped: true))
                ], label: "Entity", id: UUID())
        }
        try await update(a, changedA)
        let first = try await command(document)
        try await update(b, changedB)
        try await undoOnly(document, first)
        var column = try await column(document)
        XCTAssertEqual(try EntityTree.roots(column.entities), [a, changedB])
        _ = try await document.undo(id: UUID())
        column = try await self.column(document)
        XCTAssertEqual(try EntityTree.roots(column.entities), [changedA, changedB])
        try await update(changedA, root(1, 30, passenger: true))
        do {
            try await undoOnly(document, first)
            XCTFail("A later entity write was overwritten")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Nothing was changed")) }
    }

    func testInspectionDoesNotMoveTheCursorDropRedoOrAcceptChangesAndRejectsClearedIdentity() async throws {
        let document = try document()
        try await fill(document, x: 1, state: glass, label: "First")
        try await fill(document, x: 2, state: dirt, label: "Second")
        let second = try await command(document, first: false)
        _ = try await document.undo(id: UUID())
        let before = await document.snapshot()
        let history = await document.history()
        let inspection = try await document.inspectHistory(second)
        XCTAssertEqual(inspection.bounds, BlockSelection(.init(x: 2, y: 1, z: 1), .init(x: 2, y: 1, z: 1)))
        XCTAssertEqual(inspection.before?.state(.zero), stone)
        XCTAssertEqual(inspection.after?.state(.zero), dirt)
        let after = await document.snapshot()
        let unchanged = await document.history()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(unchanged, history)
        _ = try await document.redo(id: UUID())
        let status = await document.status()
        _ = try await document.clearHistory(revision: status.revision, id: UUID())
        do {
            _ = try await document.inspectHistory(second)
            XCTFail("Cleared history was inspected")
        } catch { XCTAssertTrue(error.localizedDescription.contains("no longer exists")) }
    }
}
