import AtlasCore
import Synchronization
import XCTest

final class AtlasTileOrderTests: XCTestCase {
    func testStableViewScoresEachTileOnceAcrossPartialWorkAndBreaksTiesByKey() throws {
        let keys = try [3, -1, 2, -2, 0].map { try AtlasTileKey(x: $0, z: 0, level: 2, side: 256) }
        let calls = Mutex(0)
        let priority = AtlasPriority { _ in
            calls.withLock { $0 += 1 }
            return 0
        }
        var order = AtlasTileOrder(keys: keys, assigned: Array(keys.indices.reversed()))
        var completed: [AtlasTileKey] = []
        while let index = order.next(priority) {
            for _ in 0..<16 { XCTAssertEqual(order.next(priority), index) }
            completed.append(keys[index])
            order.remove(index)
        }
        XCTAssertEqual(completed, keys.sorted())
        XCTAssertEqual(calls.withLock { $0 }, keys.count)
    }

    func testNewViewReordersUnfinishedTilesWithoutRescoringCompletedTiles() throws {
        let keys = try (0..<4).map { try AtlasTileKey(x: $0, z: 0, level: 2, side: 256) }
        var order = AtlasTileOrder(keys: keys, assigned: Array(keys.indices))
        let first = AtlasPriority { Double($0.x) }
        XCTAssertEqual(order.next(first), 0)
        order.remove(0)
        XCTAssertEqual(order.next(first), 1)
        let scored = Mutex<[AtlasTileKey]>([])
        let moved = AtlasPriority(revision: 1) { key in
            scored.withLock { $0.append(key) }
            return -Double(key.x)
        }
        XCTAssertEqual(order.next(moved), 3)
        XCTAssertEqual(Set(scored.withLock { $0 }), Set(keys.dropFirst()))
        XCTAssertEqual([1, 2].min(by: order.precedes), 2)
        XCTAssertEqual(order.next(moved), 3)
        order.remove(2)
        order.remove(3)
        XCTAssertEqual(order.next(moved), 1)
        order.remove(1)
        XCTAssertNil(order.next(moved))
        XCTAssertEqual(scored.withLock { $0.count }, 3)
    }

    func testWorkerPartitionsFinishEveryTileExactlyOnce() throws {
        let keys = try (0..<19).map { try AtlasTileKey(x: $0 - 9, z: 1, level: 2, side: 128) }
        let priority = AtlasPriority { Double($0.x * $0.x) }
        for workers in 1...4 {
            var finished: [Int] = []
            for worker in 0..<workers {
                let assigned = Array(stride(from: worker, to: keys.count, by: workers))
                var order = AtlasTileOrder(keys: keys, assigned: assigned)
                while let index = order.next(priority) {
                    finished.append(index)
                    order.remove(index)
                }
            }
            XCTAssertEqual(finished.sorted(), Array(keys.indices))
        }
    }

    func testEmptyAssignmentDoesNotEvaluatePriority() {
        var order = AtlasTileOrder(keys: [], assigned: [])
        XCTAssertNil(
            order.next(
                AtlasPriority { _ in
                    XCTFail("An empty worker must not score a tile")
                    return 0
                }))
    }
}
