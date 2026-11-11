import Document
import MapsCore
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class DocumentPortTests: XCTestCase {
    func testApplyUndoRedoStayInTheOpenDocument() async throws {
        let world = URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)
        let point = BlockPosition(x: -1, y: -1, z: -1)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let page = SectionPage(y: -1, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))
        let source = DocumentSource(
            column: ChunkColumn(address: point.column, dataVersion: 3955, sections: [-1: page], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        let document = WorldDocument(world: world) { _ in source }
        _ = try await document.fill(BlockSelection(point, point), with: .air, id: UUID())
        _ = try await document.undo(id: UUID())
        let undone = try await document.column(point.column)
        XCTAssertEqual(undone?.sections[-1]?.state(15, 15, 15), stone)
        _ = try await document.redo(id: UUID())
        let changed = try await document.column(point.column)
        XCTAssertEqual(changed?.sections[-1]?.state(15, 15, 15), .air)
        let reopened = WorldDocument(world: world) { _ in source }
        let current = try await reopened.column(point.column)
        let status = await reopened.status()
        XCTAssertEqual(current?.sections[-1]?.state(15, 15, 15), stone)
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(status.canRedo)
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.path))
    }
}
