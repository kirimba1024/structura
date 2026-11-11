import Document
import Voxel
import WorldModel
import XCTest

final class HistoryCapacityTests: XCTestCase {
    private func document() -> WorldDocument {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let source = DocumentSource(
            column: ChunkColumn(
                address: .init(x: 0, z: 0), dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0),
            digest: Data([1]))
        return WorldDocument(world: URL(fileURLWithPath: "/in-memory/history-capacity")) { _ in source }
    }

    func testWarningPrecedesTheLimitAndClearLetsEditingContinueFromTheCurrentState() async throws {
        let document = document()
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let selection = BlockSelection(.zero, .zero)
        for index in 0..<DocumentHistory.maximumWorldActions {
            _ = try await document.fill(selection, with: index.isMultiple(of: 2) ? .air : stone, id: UUID())
            if index == 3685 || index == 3686 {
                let warning = await document.history().capacityWarning
                if index == 3685 { XCTAssertNil(warning) } else { XCTAssertNotNil(warning) }
            }
        }
        let before = await document.snapshot()
        let status = await document.status()
        do {
            _ = try await document.fill(selection, with: .air, id: UUID())
            XCTFail("The full history accepted another action")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Clear history")) }
        let rejected = await document.snapshot()
        XCTAssertEqual(rejected.stateDigest, before.stateDigest)
        XCTAssertEqual(rejected.revision, before.revision)
        let history = try await document.clearHistory(revision: before.revision, id: UUID())
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(history.cursor, 0)
        XCTAssertNil(history.capacityWarning)
        let after = await document.snapshot()
        let cleared = await document.status()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(cleared.isDirty, status.isDirty)
        XCTAssertFalse(cleared.canUndo)
        XCTAssertFalse(cleared.canRedo)
        _ = try await document.fill(selection, with: .air, id: UUID())
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored?.sections[0]?.state(0, 0, 0), stone)
    }

    func testStaleOrCancelledClearKeepsTheHistoryAndTheCurrentView() async throws {
        let document = document()
        let selection = BlockSelection(.zero, .zero)
        _ = try await document.fill(selection, with: .air, id: UUID())
        let before = await document.snapshot()
        let history = await document.history()
        do {
            _ = try await document.clearHistory(revision: before.revision - 1, id: UUID())
            XCTFail("Stale confirmation accepted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("History changed")) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await document.clearHistory(revision: before.revision, id: UUID())
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled clear accepted")
        } catch { XCTAssertTrue(error is CancellationError) }
        let current = await document.history()
        let view = await document.snapshot()
        XCTAssertEqual(current, history)
        XCTAssertEqual(view.stateDigest, before.stateDigest)
    }
}
