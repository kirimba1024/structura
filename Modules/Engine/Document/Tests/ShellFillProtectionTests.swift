import Document
import Foundation
import Voxel
import WorldModel
import XCTest

final class ShellFillProtectionTests: XCTestCase {
    func testClearInsideIncludesProtectedInnerCellsWhileAnOuterShellLeavesTheirDataUntouched() async throws {
        let center = BlockPosition(x: 1, y: 1, z: 1)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[center.index] = 1
        for unknownPosition in [false, true] {
            let record = QuarantinedRecord(
                column: center.column, folder: "region", path: ["block_entities"], index: 0, payload: Data([1]),
                reason: "Unknown inner record", position: unknownPosition ? nil : center.vector)
            var column = ChunkColumn(
                address: center.column, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.air, stone], indices: indices)], sourceBytes: 1, fingerprint: 1)
            column.quarantined = [record]
            let source = column
            let area = BlockSelection(.zero, .init(x: 2, y: 2, z: 2))
            let outer = Set((0..<27).map { BlockPosition(x: $0 % 3, y: $0 / 9, z: ($0 / 3) % 3) }.filter { $0 != center })
            for mode in 0...3 {
                let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/shell-" + UUID().uuidString)) { address in
                    address == center.column ? DocumentSource(column: source, digest: Data([1])) : nil
                }
                let edit = RegionEdit(
                    selection: area, state: stone, shape: .shell,
                    predicate: mode == 3 ? .air : .any, cells: mode == 2 ? outer : nil, clearInside: mode != 0)
                let blocked = mode == 1
                do {
                    _ = try await document.edit([edit], label: "Shell", id: UUID())
                    if blocked { XCTFail("Clear inside accepted a protected inner record") }
                } catch {
                    if !blocked { XCTFail("An outer shell changed no protected inner data: \(error)") }
                }
                let after = try await document.column(center.column)
                XCTAssertEqual(after?.quarantined, [record])
                XCTAssertEqual(after?.sections[0]?.state(1, 1, 1), stone)
                let history = await document.history()
                XCTAssertEqual(history.entries.count, blocked ? 0 : 1)
            }
        }
    }
}
