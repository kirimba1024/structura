import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class FluidSaveTests: XCTestCase {
    func testNewWaterAndItsNeighbourReceiveOneTickAndASavedUndoCanBeWrittenAgain() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let point = BlockPosition(x: 15, y: 2, z: 3)
        let next = point + BlockDirection.east.vector
        let water = try BlockCatalog.resolve("water")
        _ = try await document.fill(BlockSelection(point, next), with: water, id: UUID())
        _ = try await document.save()
        for position in [point, next] {
            let root = try fixture.root(position.column)
            let ticks = root["fluid_ticks"]!.items.filter { $0["x"]?.integer == position.x && $0["y"]?.integer == position.y && $0["z"]?.integer == position.z }
            XCTAssertEqual(ticks.count, 1)
            XCTAssertEqual(ticks.first?["i"], .string("minecraft:water"))
            XCTAssertEqual(ticks.first?["t"], .int(5))
            XCTAssertEqual(root["test:foreign"], SaveWorldFixture.typed)
        }
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        for position in [point, next] {
            XCTAssertFalse(
                try fixture.root(position.column)["fluid_ticks"]!.items.contains {
                    $0["x"]?.integer == position.x && $0["y"]?.integer == position.y && $0["z"]?.integer == position.z
                })
        }
    }
}
