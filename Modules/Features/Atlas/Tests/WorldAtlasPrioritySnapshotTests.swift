import Atlas
import XCTest

final class WorldAtlasPrioritySnapshotTests: XCTestCase {
    func testSnapshotKeepsTheViewWithItsRevisionAndIgnoresDuplicateUpdates() throws {
        let source = WorldAtlasDemandSource()
        XCTAssertNil(source.snapshot.value)
        XCTAssertEqual(source.snapshot.revision, 0)
        let first = WorldAtlasDemand(viewport: .init(center: .init(8, 8), blocksPerPoint: 1), size: .init(64, 64), displayScale: 1)
        try source.update(first)
        let saved = source.snapshot
        try source.update(first)
        XCTAssertEqual(source.snapshot.revision, saved.revision)
        let second = WorldAtlasDemand(viewport: .init(center: .init(1032, 8), blocksPerPoint: 1), size: .init(64, 64), displayScale: 2)
        try source.update(second)
        let current = source.snapshot
        XCTAssertEqual(saved.value, first)
        XCTAssertEqual(current.value, second)
        XCTAssertEqual(current.revision, saved.revision + 1)
        source.close()
        try source.update(first)
        XCTAssertEqual(source.snapshot.value, second)
        XCTAssertEqual(source.snapshot.revision, current.revision)
    }
}
