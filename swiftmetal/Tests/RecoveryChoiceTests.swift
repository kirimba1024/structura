import XCTest
@testable import Structura

final class RecoveryChoiceTests: XCTestCase {
    private let address = ColumnAddress(x: 0,z: 0)
    private let p = BlockPosition.zero
    private let q = BlockPosition(x: 1,y: 0,z: 0)
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let glass = BlockState(name: "minecraft:glass",properties: [:])
    private let dirt = BlockState(name: "minecraft:dirt",properties: [:])

    private func column(_ a: BlockState,_ b: BlockState) throws -> ChunkColumn {
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,1),palette: [a,b],indices: [0,1],objects: [])
        return try XCTUnwrap(ClipboardColumns.build(value.compactingPalette())[address])
    }

    private func document(_ root: URL,_ name: String,_ column: ChunkColumn) async throws -> (WorldDocument,DocumentDraft) {
        let draft = DocumentDraft(file: root.appendingPathComponent(name+".json"))
        let document = WorldDocument(world: root,draft: draft) { address in
            address == column.address ? DocumentSource(column: column,digest: Data([1])) : nil
        }
        try await document.restore()
        return (document,draft)
    }

    func testKeepWorldSkipsConflictingCellsButRecoversIndependentChangesAsOneUndo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (first,draft) = try await document(root,"first",column(stone,stone))
        _ = try await first.fill(BlockSelection(p,q),with: glass,id: UUID())
        let (current,_) = try await document(root,"current",column(dirt,stone))
        let plan = try await current.recoveryPlan(from: XCTUnwrap(draft.read()?.archive),choice: .keepWorld)
        XCTAssertEqual(plan.conflicts.blocks,1)
        _ = try await current.recover(plan,id: UUID())
        let recovered = try await current.column(address)
        XCTAssertEqual(recovered?.sections[0]?.state(0,0,0),dirt)
        XCTAssertEqual(recovered?.sections[0]?.state(1,0,0),glass)
        _ = try await current.undo(id: UUID())
        let undone = try await current.column(address)
        XCTAssertEqual(undone?.sections[0]?.state(0,0,0),dirt)
        XCTAssertEqual(undone?.sections[0]?.state(1,0,0),stone)
    }

    func testUseDraftIsExplicitAndStillRejectsAChangedPreview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (first,draft) = try await document(root,"first",column(stone,stone))
        _ = try await first.fill(BlockSelection(p,q),with: glass,id: UUID())
        let (current,_) = try await document(root,"current",column(dirt,stone))
        let plan = try await current.recoveryPlan(from: XCTUnwrap(draft.read()?.archive),choice: .useDraft)
        XCTAssertEqual(plan.conflicts.blocks,1)
        _ = try await current.fill(BlockSelection(p,p),with: stone,id: UUID())
        do { _ = try await current.recover(plan,id: UUID()); XCTFail("The stale conflict decision was applied") }
        catch { XCTAssertTrue(error.localizedDescription.contains("changed after the recovery preview")) }
        let fresh = try await current.recoveryPlan(from: XCTUnwrap(draft.read()?.archive),choice: .useDraft)
        _ = try await current.recover(fresh,id: UUID())
        let recovered = try await current.column(address)
        XCTAssertEqual(recovered?.sections[0]?.state(0,0,0),glass)
        XCTAssertEqual(recovered?.sections[0]?.state(1,0,0),glass)
    }
}
